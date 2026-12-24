# frozen_string_literal: true

class ValidateStatusConstraintsOnVersions < ActiveRecord::Migration[8.1]
  def change
    validate_check_constraint :versions, name: "versions_status_null"
    validate_check_constraint :versions, name: "versions_status_inclusion"
  end
end
