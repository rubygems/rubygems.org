# frozen_string_literal: true

class AddRubygemIdVersionIdIndexToDependencies < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX_NAME = :index_dependencies_on_rubygem_id_and_version_id

  def up
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_index :dependencies, name: INDEX_NAME, algorithm: :concurrently if index_exists?(:dependencies, name: INDEX_NAME, valid: false)

      add_index :dependencies, %i[rubygem_id version_id],
        name: INDEX_NAME,
        include: :scope,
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

      remove_index :dependencies, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end
end
