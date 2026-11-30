# frozen_string_literal: true

require "test_helper"

class Avo::OrganizationsTest < ActionDispatch::IntegrationTest
  include AdminHelpers

  test "denying the MFA requirement toggle to an operator outside the rubygems.org team" do
    admin = create(:admin_github_user, :is_admin)
    info_data = admin.info_data.deep_dup
    info_data[:viewer][:organization][:teams][:edges].reject! { |edge| edge.dig(:node, :slug) == "rubygems-org" }
    admin.update!(info_data:)
    admin_sign_in_as admin
    organization = create(:organization)

    post_toggle(organization)

    assert_redirected_to avo.root_path
    assert_empty Audit.all
    refute_predicate organization.reload, :mfa_required?
  end

  test "toggling the MFA requirement as a rubygems.org operator" do
    admin_sign_in_as create(:admin_github_user, :is_admin)
    organization = create(:organization)

    post_toggle(organization)

    assert_response :success
    assert_predicate organization.reload, :mfa_required?
    audit = Audit.sole

    assert_equal "Toggle Organization MFA Requirement", audit.action
    assert_equal COMMENT, audit.comment

    post_toggle(organization)

    assert_response :success
    refute_predicate organization.reload, :mfa_required?
    assert_equal 2, Audit.count
  end

  private

  COMMENT = "Turning on MFA at the org's request"

  def post_toggle(organization)
    post "/admin/resources/organizations/actions",
      params: {
        action_id: "Avo::Actions::ToggleOrganizationMfaRequirement",
        resource_view: "show",
        fields: { avo_resource_ids: organization.to_param, comment: COMMENT }
      },
      as: :turbo_stream
  end
end
