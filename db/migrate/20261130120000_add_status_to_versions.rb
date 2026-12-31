# frozen_string_literal: true

class AddStatusToVersions < ActiveRecord::Migration[8.1]
  def change
    add_column :versions, :status, :string
  end
end
