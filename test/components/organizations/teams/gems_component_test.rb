# frozen_string_literal: true

require "test_helper"

class Organizations::Teams::GemsComponentTest < ComponentTest
  setup do
    @team = create(:organization_team, handle: "core")
    @organization = @team.organization
  end

  def org_gem(name, number: "1.0.0")
    create(:rubygem, name:, organization: @organization, number:)
  end

  def render_component(rubygems: [], assignable_rubygems: [], other_team_counts: {}, can_manage: true)
    render Organizations::Teams::GemsComponent.new(team: @team, rubygems:, assignable_rubygems:, other_team_counts:, can_manage:)
  end

  should "list gems in the given order" do
    render_component(rubygems: [org_gem("zeta"), org_gem("alpha")])

    assert_equal %w[zeta alpha], page.all("[data-testid=team-gem] [data-testid=gem-row-name]").map(&:text)
  end

  should "link each gem to its gem page and show its latest version" do
    render_component(rubygems: [org_gem("acme.client", number: "2.3.4")], can_manage: false)

    link = page.find("[data-testid=team-gem][href='/gems/acme.client']")

    assert_equal "acme.client", link.find("[data-testid=gem-row-name]").text
    assert_includes link.text, "2.3.4"
  end

  should "keep the unassign button outside the gem link" do
    render_component(rubygems: [org_gem("acme.client")])

    assert_selector "[data-testid=remove-team-gem]", count: 1
    assert_no_selector "[data-testid=team-gem] [data-testid=remove-team-gem]"
  end

  should "show unassign buttons and the picker when the viewer can manage" do
    render_component(rubygems: [org_gem("acme.client")], assignable_rubygems: [org_gem("acme-logger")])

    assert_selector "[data-testid=remove-team-gem]", count: 1, text: "Unassign"
    assert_selector "form[action='/organizations/#{@organization.handle}/teams/core/gems/acme.client']"
    assert_selector "[data-testid=add-team-gems][action='/organizations/#{@organization.handle}/teams/core/gems']"
    assert_selector "[data-testid=add-team-gems-submit]", text: "Assign selected"
  end

  should "show neither unassign buttons nor the picker when the viewer cannot manage" do
    render_component(rubygems: [org_gem("zeta")], assignable_rubygems: [org_gem("alpha")], can_manage: false)

    assert_selector "[data-testid=team-gem]", count: 1
    assert_no_selector "[data-testid=remove-team-gem]"
    assert_no_selector "[data-testid=add-team-gems]"
  end

  should "show an empty state with no gems" do
    render_component

    assert_selector "[data-testid=team-gems-empty]", text: "No gems assigned yet"
    assert_no_selector "[data-testid=team-gem]"
  end

  should "render one checkbox per assignable gem with its id and latest version" do
    alpha = org_gem("alpha", number: "2.3.4")
    beta = org_gem("beta")
    render_component(assignable_rubygems: [alpha, beta])

    values = page.all("[data-testid=add-gem-option] input[type=checkbox][name='rubygem_ids[]']").map(&:value)

    assert_equal [alpha.id.to_s, beta.id.to_s], values
    assert_text "2.3.4"
  end

  should "show how many other teams each gem is assigned to" do
    alpha = org_gem("alpha")
    beta = org_gem("beta")
    render_component(assignable_rubygems: [alpha, beta], other_team_counts: { alpha.id => 2 })

    assert_equal ["Assigned to 2 other teams", "Not assigned to team"],
      page.all("[data-testid=add-gem-other-teams]").map(&:text)
  end

  should "say one other team in the singular" do
    alpha = org_gem("alpha")
    render_component(assignable_rubygems: [alpha], other_team_counts: { alpha.id => 1 })

    assert_selector "[data-testid=add-gem-other-teams]", text: "Assigned to 1 other team"
  end

  should "ask for confirmation before unassigning a gem" do
    @team.name = "Core Team"
    render_component(rubygems: [org_gem("alpha")])

    assert_selector "[data-testid=remove-team-gem][data-confirm='Unassign alpha from Core Team?']"
  end

  should "assign without asking for confirmation" do
    render_component(assignable_rubygems: [org_gem("alpha")])

    assert_no_selector "[data-testid=add-team-gems-submit][data-confirm]"
  end

  should "omit the picker when no gems are assignable" do
    render_component(rubygems: [org_gem("zeta")])

    assert_no_selector "[data-testid=add-team-gems]"
  end
end
