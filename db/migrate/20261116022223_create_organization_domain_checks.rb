# frozen_string_literal: true

class CreateOrganizationDomainChecks < ActiveRecord::Migration[8.1]
  def change
    create_table :organization_domain_checks do |t|
      t.references :organization_domain, null: false, foreign_key: true, index: false
      t.datetime :checked_at, null: false
      t.string :result, null: false
      t.string :outcome, null: false
      t.text :message

      t.timestamps
    end

    add_index :organization_domain_checks, %i[organization_domain_id checked_at id],
      order: { checked_at: :desc, id: :desc }, name: :index_organization_domain_checks_on_domain_latest
  end
end
