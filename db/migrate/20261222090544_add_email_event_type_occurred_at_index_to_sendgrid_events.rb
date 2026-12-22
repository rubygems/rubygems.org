# frozen_string_literal: true

class AddEmailEventTypeOccurredAtIndexToSendgridEvents < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX_NAME = :index_sendgrid_events_on_email_and_event_type_and_occurred_at

  def up
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_index :sendgrid_events, name: INDEX_NAME, algorithm: :concurrently if index_exists?(:sendgrid_events, name: INDEX_NAME, valid: false)

      add_index :sendgrid_events, %i[email event_type occurred_at],
        name: INDEX_NAME,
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

      remove_index :sendgrid_events, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end
end
