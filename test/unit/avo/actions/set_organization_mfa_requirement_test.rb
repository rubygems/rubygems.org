# frozen_string_literal: true

require "test_helper"

class ToggleOrganizationMfaRequirementTest < ActiveSupport::TestCase
  COMMENT = "Requested by the organization 1234567"

  setup do
    @organization = create(:organization, handle: "mfa-org")
    @current_user = create(:admin_github_user, :is_admin)
  end

  should "turn the requirement on" do
    handle_toggle

    assert_predicate @organization.reload, :mfa_required?

    audit = @organization.audits.sole

    assert_equal @organization, audit.auditable
    assert_equal "Toggle Organization MFA Requirement", audit.action
    assert_equal @current_user, audit.admin_github_user
    assert_equal COMMENT, audit.comment
  end

  should "turn the requirement off" do
    @organization.update!(mfa_required: true)

    handle_toggle

    refute_predicate @organization.reload, :mfa_required?

    audit = @organization.audits.sole

    assert_equal "Toggle Organization MFA Requirement", audit.action
    assert_equal @current_user, audit.admin_github_user
  end

  should "name the org and the new state in the confirmation" do
    message = confirmation_for(@organization)

    assert_includes message, "mfa-org"
    assert_includes message, "turn on"

    @organization.update!(mfa_required: true)
    message = confirmation_for(@organization)

    assert_includes message, "mfa-org"
    assert_includes message, "turn off"
  end

  should "be visible on show to rubygems-org" do
    action_mock = Data.define(:current_user, :view).new(current_user: @current_user, view: :show)

    assert action_mock.instance_exec(&Avo::Actions::ToggleOrganizationMfaRequirement.visible)
  end

  should "not be visible on index" do
    action_mock = Data.define(:current_user, :view).new(current_user: @current_user, view: :index)

    refute action_mock.instance_exec(&Avo::Actions::ToggleOrganizationMfaRequirement.visible)
  end

  private

  def confirmation_for(record)
    Data.define(:record).new(record:).instance_exec(&Avo::Actions::ToggleOrganizationMfaRequirement.message)
  end

  def handle_toggle
    resource = Avo::Resources::Organization.new.hydrate(record: @organization)
    action = Avo::Actions::ToggleOrganizationMfaRequirement.new(
      record: @organization, resource:, user: @current_user, view: :show
    )
    action.handle(
      current_user: @current_user,
      resource:,
      records: [@organization],
      fields: { comment: COMMENT }.with_indifferent_access,
      query: nil
    )
  end
end
