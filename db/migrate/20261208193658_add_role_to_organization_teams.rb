# frozen_string_literal: true

class AddRoleToOrganizationTeams < ActiveRecord::Migration[8.1]
  def change
    add_column :organization_teams, :role, :integer, default: 0, null: false
  end
end
