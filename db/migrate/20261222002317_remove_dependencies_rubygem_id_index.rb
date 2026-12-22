# frozen_string_literal: true

class RemoveDependenciesRubygemIdIndex < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX_NAME = :index_dependencies_on_rubygem_id
  COVERING_INDEX_NAME = :index_dependencies_on_rubygem_id_and_version_id

  def up
    unless index_exists?(:dependencies, %i[rubygem_id version_id], name: COVERING_INDEX_NAME, include: :scope, valid: true)
      raise ActiveRecord::MigrationError, "The covering dependencies index must exist and be valid"
    end

    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_index :dependencies, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end

  def down
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_index :dependencies, name: INDEX_NAME, algorithm: :concurrently if index_exists?(:dependencies, name: INDEX_NAME, valid: false)

      add_index :dependencies, :rubygem_id,
        name: INDEX_NAME,
        algorithm: :concurrently,
        if_not_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end
end
