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

    post "/admin/resources/organizations/actions",
      params: {
        action_id: "Avo::Actions::ToggleOrganizationMfaRequirement",
        resource_view: "show",
        fields: { avo_resource_ids: organization.to_param, comment: "Turning on MFA at the org's request" }
      },
      as: :turbo_stream

    assert_redirected_to avo.root_path
    assert_empty Audit.all
    refute_predicate organization.reload, :mfa_required?
  end
end
