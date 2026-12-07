# frozen_string_literal: true

class AddDefaultToOrganizationTeams < ActiveRecord::Migration[8.1]
  def change
    add_column :organization_teams, :default, :boolean, null: false, default: false
  end
end
