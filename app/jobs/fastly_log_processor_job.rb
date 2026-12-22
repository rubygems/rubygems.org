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
    FastlyLogProcessor.new(bucket, key).perform
  ensure
    self.class.perform_later(bucket:, key:) if LogTicket.pending.exists?
  end
end
