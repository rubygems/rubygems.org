# frozen_string_literal: true

require "zlib"

class FastlyLogProcessor
  class LogFileNotFoundError < ::StandardError; end

  BATCH_SIZE = 30

  extend StatsD::Instrument

  attr_accessor :bucket, :key

  def initialize(bucket = nil, key = nil, batch_size: BATCH_SIZE)
    @bucket = bucket
    @key = key
    @batch_size = batch_size
  end

  def perform
    StatsD.increment("fastly_log_processor.started")

    tickets = LogTicket.pop_batch(limit: @batch_size, key: key, directory: bucket)
    if tickets.empty?
      StatsD.increment("fastly_log_processor.extra")
      return
    end

    committed = false
    counts, processed_tickets, download_error = collect_download_counts(tickets)

    if processed_tickets.any?
      processed_count = processed_tickets.sum { |_, count| count }
      updated_gem_downloads = commit_batch(counts, processed_tickets, processed_count)
      committed = true
      GemDownload.sync_search_index(updated_gem_downloads) if updated_gem_downloads
      StatsD.gauge("fastly_log_processor.processed_count", processed_count)
    else
      committed = true
    end

    raise download_error if download_error
  rescue StandardError
    mark_tickets_failed(tickets) if tickets && !committed
    raise
  end
  statsd_count_success :perform, "fastly_log_processor.perform"
  statsd_measure :perform, "fastly_log_processor.job_performance"

  PATH_PATTERN = %r{/gems/(?<path>.+)\.gem}
  private_constant :PATH_PATTERN

  # Takes an enumerator of log lines and returns a hash of download counts
  # E.g.
  #   {
  #     'rails-4.0.0' => 25,
  #     'rails-4.2.0' => 50
  #   }
  def download_counts(log_ticket)
    file = log_ticket.body
    raise LogFileNotFoundError if file.nil?

    ok_status           = Rack::Utils::SYMBOL_TO_STATUS_CODE[:ok]
    not_modified_status = Rack::Utils::SYMBOL_TO_STATUS_CODE[:not_modified]

    file.each_line.with_object(Hash.new(0)) do |log_line, accum|
      path, response_code = log_line.split[10, 2]
      case response_code.to_i
      # Only count successful downloads
      # NB: we consider a 304 response a download attempt
      when ok_status, not_modified_status
        if (match = PATH_PATTERN.match(path))
          accum[match[:path]] += 1
        end
      end
    end
  end

  private

  def collect_download_counts(tickets)
    counts = Hash.new(0)
    processed_tickets = []
    last_error = nil

    tickets.each do |ticket|
      ticket_counts = download_counts(ticket)
      ticket_processed_count = 0
      ticket_counts.each do |path, count|
        counts[path] += count
        ticket_processed_count += count
      end
      processed_tickets << [ticket, ticket_processed_count]
    rescue StandardError => e
      mark_ticket_failed(ticket)
      Rails.error.report(last_error) if last_error
      last_error = e
    end

    [counts, processed_tickets, last_error]
  end

  def commit_batch(counts, processed_tickets, processed_count)
    StatsD.gauge("fastly_log_processor.processed_versions_count", counts.count)
    Rails.logger.info "Processed Fastly log batch: tickets=#{processed_tickets.size} versions=#{counts.size} downloads=#{processed_count}"

    updates = GemDownload.prepare_bulk_update(counts)
    if updates
      GemDownload.for_all_gems.with_lock do
        result = GemDownload.apply_bulk_update(updates)
        mark_tickets_processed(processed_tickets)
        result
      end
    else
      LogTicket.transaction { mark_tickets_processed(processed_tickets) }
      nil
    end
  end

  def mark_tickets_processed(processed_tickets)
    processed_tickets.each do |ticket, count|
      ticket.update!(status: "processed", processed_count: count)
    end
  end

  def mark_tickets_failed(tickets)
    tickets.each { |ticket| mark_ticket_failed(ticket) }
  end

  def mark_ticket_failed(ticket)
    ticket.reload
    ticket.update(status: "failed") if ticket.processing?
  rescue StandardError => e
    Rails.error.report(e)
  end
end
