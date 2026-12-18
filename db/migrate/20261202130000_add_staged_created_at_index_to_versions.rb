# frozen_string_literal: true

class AddStagedCreatedAtIndexToVersions < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      if index_exists?(:versions, name: :index_versions_on_created_at_staged, valid: false)
        remove_index :versions, name: :index_versions_on_created_at_staged, algorithm: :concurrently
      end

      add_index :versions, :created_at,
        name: :index_versions_on_created_at_staged,
        where: "status = 'staged'",
        algorithm: :concurrently,
        if_not_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end

  def down
    remove_index :versions, name: :index_versions_on_created_at_staged, algorithm: :concurrently, if_exists: true
  end
end
