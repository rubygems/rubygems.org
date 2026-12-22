# frozen_string_literal: true

class AddVersionsCountCacheToRubygems < ActiveRecord::Migration[8.1]
  def change
    add_column :rubygems, :versions_count, :integer, default: 0, null: false
  end
end
