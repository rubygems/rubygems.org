# frozen_string_literal: true

class AddIndexerCoveringIndexToVersions < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX_NAME = :index_versions_on_rubygem_id_for_indexer

  def up
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_index :versions, name: INDEX_NAME, algorithm: :concurrently if index_exists?(:versions, name: INDEX_NAME, valid: false)

      add_index :versions, :rubygem_id,
        name: INDEX_NAME,
        include: %i[number platform position prerelease latest],
        where: "indexed AND ruby_abi IS NULL",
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

      remove_index :versions, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end
end
