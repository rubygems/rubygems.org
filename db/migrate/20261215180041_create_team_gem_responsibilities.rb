# frozen_string_literal: true

class CreateTeamGemResponsibilities < ActiveRecord::Migration[8.1]
  def change
    create_table :team_gem_responsibilities do |t|
      t.references :organization_team, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :rubygem, null: false, foreign_key: { on_delete: :cascade }

      t.timestamps
    end

    add_index :team_gem_responsibilities, %i[organization_team_id rubygem_id], unique: true,
      name: "index_team_gem_responsibilities_on_team_and_rubygem"
  end
end
