# frozen_string_literal: true

require "test_helper"

class TeamGemResponsibilityTest < ActiveSupport::TestCase
  setup do
    @team = create(:organization_team)
    @organization = @team.organization
  end

  should "be valid for a gem of the team's organization" do
    rubygem = create(:rubygem, organization: @organization)

    assert_predicate TeamGemResponsibility.new(organization_team: @team, rubygem:), :valid?
  end

  should "reject the same gem twice on a team" do
    existing = create(:team_gem_responsibility, organization_team: @team)
    duplicate = TeamGemResponsibility.new(organization_team: @team, rubygem: existing.rubygem)

    refute_predicate duplicate, :valid?
    assert_includes duplicate.errors[:rubygem_id], "has already been taken"
  end

  should "reject a gem from another organization" do
    responsibility = TeamGemResponsibility.new(organization_team: @team, rubygem: create(:rubygem, organization: create(:organization)))

    refute_predicate responsibility, :valid?
    assert_includes responsibility.errors[:rubygem], "must belong to the team's organization"
  end

  should "reject a gem with no organization" do
    responsibility = TeamGemResponsibility.new(organization_team: @team, rubygem: create(:rubygem))

    refute_predicate responsibility, :valid?
    assert_includes responsibility.errors[:rubygem], "must belong to the team's organization"
  end
end
