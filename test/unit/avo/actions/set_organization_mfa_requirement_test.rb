# frozen_string_literal: true

require "test_helper"

class SetOrganizationMfaRequirementTest < ActiveSupport::TestCase
  COMMENT = "Requested by the organization 1234567"

  setup do
    @organization = create(:organization, handle: "mfa-org")
    @current_user = create(:admin_github_user, :is_admin)
  end

  should "turn the requirement on" do
    handle_set("on")

    assert_predicate @organization.reload, :mfa_required?

    audit = @organization.audits.sole

    assert_equal @organization, audit.auditable
    assert_equal "Set Organization MFA Requirement", audit.action
    assert_equal @current_user, audit.admin_github_user
    assert_equal COMMENT, audit.comment
  end

  should "turn the requirement off" do
    @organization.update!(mfa_required: true)

    handle_set("off")

    refute_predicate @organization.reload, :mfa_required?

    audit = @organization.audits.sole

    assert_equal "Set Organization MFA Requirement", audit.action
    assert_equal @current_user, audit.admin_github_user
  end

  should "keep the requirement on when on is chosen again" do
    @organization.update!(mfa_required: true)

    handle_set("on")

    assert_predicate @organization.reload, :mfa_required?
  end

  should "keep the requirement off when off is chosen again" do
    handle_set("off")

    refute_predicate @organization.reload, :mfa_required?
  end

  should "reject a submission without a choice" do
    @organization.update!(mfa_required: true)

    action = handle_set(nil)

    assert_predicate @organization.reload, :mfa_required?
    assert_empty @organization.audits
    assert(action.response[:messages].any? { it[:type] == :error && it[:body] == "Choose whether MFA is required" })
  end

  should "reject an unknown choice" do
    action = handle_set("maybe")

    refute_predicate @organization.reload, :mfa_required?
    assert_empty @organization.audits
    assert(action.response[:messages].any? { it[:type] == :error && it[:body] == "Choose whether MFA is required" })
  end

  should "name the org and its current state in the confirmation" do
    message = confirmation_for(@organization)

    assert_includes message, "mfa-org"
    assert_includes message, "currently not required"

    @organization.update!(mfa_required: true)
    message = confirmation_for(@organization)

    assert_includes message, "currently required"
  end

  should "be visible on show to rubygems-org" do
    action_mock = Data.define(:current_user, :view).new(current_user: @current_user, view: :show)

    assert action_mock.instance_exec(&Avo::Actions::SetOrganizationMfaRequirement.visible)
  end

  should "not be visible on index" do
    action_mock = Data.define(:current_user, :view).new(current_user: @current_user, view: :index)

    refute action_mock.instance_exec(&Avo::Actions::SetOrganizationMfaRequirement.visible)
  end

  private

  def confirmation_for(record)
    Data.define(:record).new(record:).instance_exec(&Avo::Actions::SetOrganizationMfaRequirement.message)
  end

  def handle_set(choice)
    resource = Avo::Resources::Organization.new.hydrate(record: @organization)
    action = Avo::Actions::SetOrganizationMfaRequirement.new(
      record: @organization, resource:, user: @current_user, view: :show
    )
    action.handle(
      current_user: @current_user,
      resource:,
      records: [@organization],
      fields: { comment: COMMENT, mfa_required: choice }.with_indifferent_access,
      query: nil
    )
    action
  end
end
