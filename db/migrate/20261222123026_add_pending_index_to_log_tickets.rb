# frozen_string_literal: true

class AddPendingIndexToLogTickets < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX_NAME = :index_log_tickets_on_id_where_pending

  def up
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_index :log_tickets, name: INDEX_NAME, algorithm: :concurrently if index_exists?(:log_tickets, name: INDEX_NAME, valid: false)

      add_index :log_tickets, :id,
        name: INDEX_NAME,
        where: "status = 'pending'",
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

      remove_index :log_tickets, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end
end
