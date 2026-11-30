# frozen_string_literal: true

class AddMfaRequiredToOrganizations < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :mfa_required, :boolean, null: false, default: false
  end
end
