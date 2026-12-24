# frozen_string_literal: true

class AddStatusConstraintsToVersions < ActiveRecord::Migration[8.1]
  def change
    add_check_constraint :versions, "status IS NOT NULL", name: "versions_status_null", validate: false
    add_check_constraint :versions, "status IN ('pushing', 'staged', 'published', 'yanked')",
      name: "versions_status_inclusion", validate: false
  end
end
