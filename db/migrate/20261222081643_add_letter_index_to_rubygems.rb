# frozen_string_literal: true

class AddLetterIndexToRubygems < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX_NAME = :index_rubygems_on_letter_and_name_where_indexed

  def up
    lock_timeout = select_value("SHOW lock_timeout")
    begin
      safety_assured { execute "SET lock_timeout = 0" }

      remove_index :rubygems, name: INDEX_NAME, algorithm: :concurrently if index_exists?(:rubygems, name: INDEX_NAME, valid: false)

      add_index :rubygems, "upper(left(name, 1)), name",
        name: INDEX_NAME,
        where: "indexed = true",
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

      remove_index :rubygems, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
    ensure
      safety_assured { execute "SET lock_timeout = #{connection.quote(lock_timeout)}" }
    end
  end
end
