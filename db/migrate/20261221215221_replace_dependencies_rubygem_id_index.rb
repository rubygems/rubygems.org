# frozen_string_literal: true

class ReplaceDependenciesRubygemIdIndex < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  NEW_INDEX_NAME = :index_dependencies_on_rubygem_id_and_version_id
  OLD_INDEX_NAME = :index_dependencies_on_rubygem_id

  def up
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_invalid_index(NEW_INDEX_NAME)
      add_index :dependencies, %i[rubygem_id version_id],
        name: NEW_INDEX_NAME,
        include: :scope,
        algorithm: :concurrently,
        if_not_exists: true

      remove_index :dependencies, name: OLD_INDEX_NAME,
        algorithm: :concurrently, if_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end

  def down
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_invalid_index(OLD_INDEX_NAME)
      add_index :dependencies, :rubygem_id,
        name: OLD_INDEX_NAME,
        algorithm: :concurrently,
        if_not_exists: true

      remove_index :dependencies, name: NEW_INDEX_NAME,
        algorithm: :concurrently, if_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end

  private

  def remove_invalid_index(name)
    return unless index_exists?(:dependencies, name: name, valid: false)

    remove_index :dependencies, name: name, algorithm: :concurrently
  end
end
