# frozen_string_literal: true

class AddMostRecentAndDisplayOrderIndexesToVersions < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!
  LATEST_INDEX_NAME = :index_versions_on_rubygem_id_and_position_where_latest
  POSITION_INDEX_NAME = :index_versions_on_rubygem_id_and_position

  def up
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_invalid_index(LATEST_INDEX_NAME)
      add_index :versions, %i[rubygem_id position],
        name: LATEST_INDEX_NAME,
        where: "latest = true",
        algorithm: :concurrently,
        if_not_exists: true

      remove_invalid_index(POSITION_INDEX_NAME)
      add_index :versions, %i[rubygem_id position],
        name: POSITION_INDEX_NAME,
        algorithm: :concurrently,
        if_not_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end

  def down
    remove_index :versions, name: POSITION_INDEX_NAME, algorithm: :concurrently, if_exists: true
    remove_index :versions, name: LATEST_INDEX_NAME, algorithm: :concurrently, if_exists: true
  end

  private

  def remove_invalid_index(name)
    return unless index_exists?(:versions, name: name, valid: false)

    remove_index :versions, name: name, algorithm: :concurrently
  end
end
