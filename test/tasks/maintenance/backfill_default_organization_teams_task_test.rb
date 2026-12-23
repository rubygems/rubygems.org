# frozen_string_literal: true

require "test_helper"

class Maintenance::BackfillDefaultOrganizationTeamsTaskTest < ActiveSupport::TestCase
  setup do
    @task = Maintenance::BackfillDefaultOrganizationTeamsTask.new
  end

  def organization_without_default_team
    create(:organization).tap do |organization|
      OrganizationTeam.where(organization:).delete_all
    end
  end

  test "#collection includes only organizations without a default team and excludes soft-deleted ones" do
    needs_backfill = organization_without_default_team
    create(:organization)
    deleted = organization_without_default_team
    deleted.update_column(:deleted_at, Time.current)

    assert_equal [needs_backfill], @task.collection.to_a
  end

  test "#process creates the default team with confirmed members only and no event actor" do
    organization = organization_without_default_team
    confirmed = create(:membership, organization:)
    create(:membership, :pending, organization:)

    @task.process(@task.collection.find(organization.id))

    team = organization.organization_teams.default_teams.sole

    assert_equal [confirmed], team.memberships.to_a
    assert_nil organization.events.find_by(tag: Events::OrganizationEvent::TEAM_CREATED).additional.actor_gid
    assert_nil organization.events.find_by(tag: Events::OrganizationEvent::TEAM_MEMBER_ADDED).additional.actor_gid
  end

  test "#process does nothing when a default team appeared after loading" do
    organization = organization_without_default_team
    stale = @task.collection.find(organization.id)
    Organization.find(organization.id).create_default_team!(actor: nil)

    assert_no_difference -> { OrganizationTeam.count } do
      @task.process(stale)
    end
  end

  test "#process skips an organization soft-deleted after loading" do
    organization = organization_without_default_team
    stale = @task.collection.find(organization.id)
    Organization.find(organization.id).update_column(:deleted_at, Time.current)

    assert_no_difference -> { OrganizationTeam.count } do
      @task.process(stale)
    end
  end

  test "#process uses the next free handle when a regular team has the default handle" do
    organization = organization_without_default_team
    create(:organization_team, organization:, handle: "all-members")

    @task.process(@task.collection.find(organization.id))

    assert_equal "all-members-2", organization.organization_teams.default_teams.sole.handle
  end
end
