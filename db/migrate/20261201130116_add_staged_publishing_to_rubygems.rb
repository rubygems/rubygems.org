# frozen_string_literal: true

class AddStagedPublishingToRubygems < ActiveRecord::Migration[8.1]
  def change
    add_column :rubygems, :staged_publishing, :boolean, default: false, null: false
  end
end
