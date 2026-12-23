# frozen_string_literal: true

class FastlyLogProcessorJob < ApplicationJob
  queue_as :default
  queue_with_priority PRIORITIES.fetch(:stats)

  include GoodJob::ActiveJobExtensions::Concurrency

  good_job_control_concurrency_with(
    enqueue_limit: 1,
    perform_limit: 1,
    key: name
  )

  retry_on GoodJob::ActiveJobExtensions::Concurrency::ConcurrencyExceededError,
    wait: 15.seconds,
    attempts: Float::INFINITY

  def perform(bucket: nil, key: nil)
    failed = false
    FastlyLogProcessor.new(bucket, key).perform
  rescue StandardError
    failed = true
    raise
  ensure
    enqueue_remaining_tickets(suppress_errors: failed)
  end

  private

  def enqueue_remaining_tickets(suppress_errors:)
    directory, key = LogTicket.pending.order(:id).pick(:directory, :key)
    self.class.perform_later(bucket: directory, key:) if key
  rescue StandardError => e
    raise unless suppress_errors

    Rails.error.report(e)
  end
end
