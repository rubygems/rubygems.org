# frozen_string_literal: true

class GoodJobStatsDJob < ApplicationJob
  queue_as "stats"

  REPORTED_STATES = %w[scheduled retried queued running discarded].freeze

  def perform
    query = GoodJob::Job.group(:queue_name, :priority, :job_class)
    state_counts = REPORTED_STATES.index_with { |state| query.public_send(state).count }
    gauge "count", state_counts

    nil
  end

  def gauge(key, values)
    values.each do |state, tags|
      tags.each do |(queue, priority, job_class), value|
        StatsD.gauge("good_job.#{key}", value, tags: ["state:#{state}", "queue:#{queue}", "priority:#{priority}", "job_class:#{job_class}"])
      end
    end
  end
end
