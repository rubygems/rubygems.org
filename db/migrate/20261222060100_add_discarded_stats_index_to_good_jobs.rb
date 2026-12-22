# frozen_string_literal: true

class AddDiscardedStatsIndexToGoodJobs < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX_NAME = :index_good_jobs_on_queue_priority_job_class_when_discarded

  def up
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_index :good_jobs, name: INDEX_NAME, algorithm: :concurrently if index_exists?(:good_jobs, name: INDEX_NAME, valid: false)

      add_index :good_jobs, %i[queue_name priority job_class],
        name: INDEX_NAME,
        where: "retried_good_job_id IS NULL AND finished_at IS NOT NULL AND error IS NOT NULL",
        algorithm: :concurrently,
        if_not_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end

  def down
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_index :good_jobs, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end
end
