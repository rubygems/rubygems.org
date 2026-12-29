# frozen_string_literal: true

class Indexer < ApplicationJob
  extend StatsD::Instrument
  include TraceTagger

  queue_with_priority PRIORITIES.fetch(:push)

  include GoodJob::ActiveJobExtensions::Concurrency

  good_job_control_concurrency_with(
    # Maximum number of jobs with the concurrency key to be
    # concurrently enqueued (excludes performing jobs)
    #
    # Because the indexer job only uses current state at time of perform,
    # it makes no sense to enqueue more than one at a time
    enqueue_limit: 1,
    perform_limit: 1,
    key: name
  )

  def perform
    log "Updating the index"
    update_index
    purge_cdn
    log "Finished updating the index"
  end
  statsd_count_success :perform, "Indexer.perform"
  statsd_measure :perform, "Indexer.perform"

  private

  def stringify(value)
    final = ActiveSupport::Gzip::Stream.new
    gzip = Zlib::GzipWriter.new(final)
    Marshal.dump(value, gzip)
    gzip.close

    final.string
  end

  def upload(key, value)
    RubygemFs.instance.store(key, stringify(value), metadata: { "surrogate-key" => "full-index" })
  end

  def update_index
    latest = prerelease = nil
    trace("gemcutter.indexer.index", resource: "specs.4.8.gz") do
      specs, latest, prerelease = split_indexes(Version.rows_for_indexes)
      upload("specs.4.8.gz", specs)
      log "Uploaded all specs index"
    end
    trace("gemcutter.indexer.index", resource: "latest_specs.4.8.gz") do
      upload("latest_specs.4.8.gz", latest)
      log "Uploaded latest specs index"
    end
    trace("gemcutter.indexer.index", resource: "prerelease_specs.4.8.gz") do
      upload("prerelease_specs.4.8.gz", prerelease)
      log "Uploaded prerelease specs index"
    end
  end

  def purge_cdn
    log "Purged index urls from fastly" if Fastly.purge_key("full-index")
  end

  def split_indexes(data)
    versions  = Hash.new { |h, k| h[k] = Gem::Version.new(k.strip) }
    platforms = Hash.new { |h, k| h[k] = k }
    specs = []
    latest = []
    prerelease = []

    data.each do |row|
      is_latest = row.pop
      is_prerelease = row.pop
      row[1] = versions[row[1]]
      row[2] = platforms[row[2]]

      specs << row if is_prerelease == false
      prerelease << row if is_prerelease
      latest << row if is_latest
    end

    [specs, latest, prerelease]
  end

  def log(message)
    logger.info message
  end
end
