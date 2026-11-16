# frozen_string_literal: true

class Events::OrganizationEvent < ApplicationRecord
  belongs_to :organization

  include Events::Tags

  CREATED = define_event "organization:created" do
    attribute :name, :string
    attribute :actor_gid, :global_id
  end

  RUBYGEM_ADDED = define_event "organization:rubygem:added" do
    attribute :rubygem, :string
    attribute :added_by, :string

    attribute :rubygem_gid, :global_id
    attribute :actor_gid, :global_id
  end

  TEAM_CREATED = define_event "organization:team:created" do
    attribute :team, :string
    attribute :created_by, :string

    attribute :team_gid, :global_id
    attribute :actor_gid, :global_id
  end

  DOMAIN_ADDED = define_event "organization:domain:added" do
    attribute :domain, :string
    # The TXT value issued for the domain.
    attribute :txt_record_value, :string
    attribute :actor_gid, :global_id
  end

  DOMAIN_DELETED = define_event "organization:domain:deleted" do
    attribute :domain, :string
    # The TXT value the domain had; the event is the only record of it after the hard delete.
    attribute :txt_record_value, :string
    attribute :actor_gid, :global_id
  end
end
