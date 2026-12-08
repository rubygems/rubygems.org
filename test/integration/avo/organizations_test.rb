# frozen_string_literal: true

require "test_helper"

class Avo::OrganizationsTest < ActionDispatch::IntegrationTest
  include AdminHelpers

  test "denying the MFA requirement action to an operator outside the rubygems.org team" do
    admin = create(:admin_github_user, :is_admin)
    info_data = admin.info_data.deep_dup
    info_data[:viewer][:organization][:teams][:edges].reject! { |edge| edge.dig(:node, :slug) == "rubygems-org" }
    admin.update!(info_data:)
    admin_sign_in_as admin
    organization = create(:organization)

    post_set(organization, "on")

    assert_redirected_to avo.root_path
    assert_empty Audit.all
    refute_predicate organization.reload, :mfa_required?
  end

  test "setting the MFA requirement as a rubygems.org operator" do
    admin_sign_in_as create(:admin_github_user, :is_admin)
    organization = create(:organization)

    post_set(organization, "on")

    assert_response :success
    assert_predicate organization.reload, :mfa_required?
    audit = Audit.sole

    assert_equal "Set Organization MFA Requirement", audit.action
    assert_equal COMMENT, audit.comment

    post_set(organization, "off")

    assert_response :success
    refute_predicate organization.reload, :mfa_required?
    assert_equal 2, Audit.count
  end

  test "submitting the confirmed choice twice does not flip the MFA requirement back" do
    admin_sign_in_as create(:admin_github_user, :is_admin)
    organization = create(:organization)

    post_set(organization, "on")
    post_set(organization, "on")

    assert_predicate organization.reload, :mfa_required?
    assert_equal 2, Audit.count
  end

  test "rendering the MFA requirement form with radio options" do
    admin_sign_in_as create(:admin_github_user, :is_admin)
    organization = create(:organization)

    get "/admin/resources/organizations/#{organization.to_param}/actions?action_id=Avo::Actions::SetOrganizationMfaRequirement"

    assert_response :success
    assert_select "input[type=radio][name=?][value=on]", "fields[mfa_required]"
    assert_select "input[type=radio][name=?][value=off]", "fields[mfa_required]"
    assert_select "input[type=radio][checked]", count: 0
  end

  private

  COMMENT = "Turning on MFA at the org's request"

  def post_set(organization, choice)
    post "/admin/resources/organizations/actions",
      params: {
        action_id: "Avo::Actions::SetOrganizationMfaRequirement",
        resource_view: "show",
        fields: { avo_resource_ids: organization.to_param, comment: COMMENT, mfa_required: choice }
      },
      as: :turbo_stream
  end
end
