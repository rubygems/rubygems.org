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

  def perform(bucket: nil, key: nil)
    failed = false
    FastlyLogProcessor.new(bucket, key).perform
  rescue StandardError
    failed = true
    raise
  ensure
    enqueue_remaining_tickets(bucket:, key:, suppress_errors: failed)
  end

  private

  def enqueue_remaining_tickets(bucket:, key:, suppress_errors:)
    self.class.perform_later(bucket:, key:) if LogTicket.pending.exists?
  rescue StandardError => e
    raise unless suppress_errors

    Rails.error.report(e)
  end
end
