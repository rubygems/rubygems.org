# frozen_string_literal: true

require "test_helper"

class OrganizationsTest < ActionDispatch::IntegrationTest
  setup do
    @user = create(:user, remember_token_expires_at: Gemcutter::REMEMBER_FOR.from_now)
    post session_path(session: { who: @user.handle, password: PasswordHelpers::SECURE_TEST_PASSWORD })
  end

  test "should show an organization" do
    organization = create(:organization, owners: [@user], handle: "arrakis", name: "Arrakis")
    organization.rubygems << create(:rubygem, name: "arrakis", number: "1.0.0")

    get organization_path(organization)

    assert_response :success
    assert page.has_content? "arrakis"
  end

  test "should show an organization when signed out" do
    organization = create(:organization, owners: [@user], handle: "arrakis", name: "Arrakis")
    delete sign_out_path

    get organization_path(organization)

    assert_response :success
  end

  test "should render not found when an organization doesn't exist" do
    get organization_path("nonexistent")

    assert_response :not_found
  end

  test "should list no organization for a user with none" do
    get "/organizations"

    assert_response :success
    assert page.has_content? "You are not a member of any organizations."
  end

  test "should list organizations for a user" do
    organization = create(:organization, owners: [@user])

    get organizations_path

    assert_response :success
    assert page.has_content? organization.name
  end

  test "should render organization edit form" do
    organization = create(:organization, owners: [@user])

    get edit_organization_path(organization)

    assert_response :success
    assert_select "form[action=?]", organization_path(organization)
    assert_select "input[name=?]", "organization[name]"
  end

  test "should update an organization display name" do
    organization = create(:organization, owners: [@user])

    patch organization_path(organization), params: {
      organization: { name: "New Name" }
    }

    assert_redirected_to organization_path(organization)
    follow_redirect!

    assert page.has_content? "New Name"
  end

  test "should render user roles for users in the organization" do
    organization = create(:organization, owners: [@user])

    get organization_path(organization)

    assert page.has_content? "#{@user.handle} owner", normalize_ws: true
  end

  test "should not render user roles for users outside the organization" do
    owner = create(:user)
    organization = create(:organization, owners: [owner])

    get organization_path(organization)

    refute page.has_content? "#{owner.handle} owner", normalize_ws: true
  end

  test "should render an invite button for admins+" do
    organization = create(:organization, owners: [@user])

    get organization_path(organization)

    assert_select "a[href=?]", new_organization_membership_path(organization), text: "Invite"
  end

  test "should not render the invite button for users with less access than admins" do
    organization = create(:organization, maintainers: [@user])

    get organization_path(organization)

    refute page.has_content? "Invite"
  end

  test "anonymous organization show request sets public cache headers" do
    organization = create(:organization, owners: [@user], handle: "arrakis", name: "Arrakis")
    reset!

    get organization_path(organization)

    assert_response :success
    assert_nil response.headers["Set-Cookie"]
    assert_includes response.headers["Cache-Control"], "public"
    assert_includes response.headers["Surrogate-Control"], "max-age=60"
    assert_equal "organization/arrakis", response.headers["Surrogate-Key"]
  end

  test "anonymous organization show request with sort param or cookie does not set public cache headers" do
    organization = create(:organization, owners: [@user], handle: "arrakis", name: "Arrakis")
    reset!

    get organization_path(organization), params: { sort: "name" }

    assert_response :success
    refute_includes response.headers["Cache-Control"], "public"
    assert_nil response.headers["Surrogate-Control"]

    get organization_path(organization)

    assert_response :success
    refute_includes response.headers["Cache-Control"], "public"
    assert_nil response.headers["Surrogate-Control"]
  end

  test "authenticated organization show request does not set public cache headers" do
    organization = create(:organization, owners: [@user], handle: "arrakis", name: "Arrakis")

    get organization_path(organization)

    assert_response :success
    refute_includes response.headers["Cache-Control"], "public"
    assert_equal "max-age=0", response.headers["Surrogate-Control"]
  end

  test "edit form shows an enabled mfa checkbox when off" do
    organization = create(:organization, owners: [@user])

    get edit_organization_path(organization)

    assert_response :success
    assert_select "[data-testid=organization-mfa-required]:not([disabled])"
  end

  test "owner turns on the mfa requirement" do
    enable_mfa(@user)
    organization = create(:organization, owners: [@user])

    patch organization_path(organization), params: {
      organization: { name: organization.name, mfa_required: "1" }
    }

    assert_redirected_to organization_path(organization)
    assert_predicate organization.reload, :mfa_required?
  end

  test "edit form disables the checkbox once on" do
    enable_mfa(@user)
    organization = create(:organization, owners: [@user], mfa_required: true)

    get edit_organization_path(organization)

    assert_response :success
    assert_select "[data-testid=organization-mfa-required][disabled][checked]"
    assert_select "input[type=hidden][name=?]", "organization[mfa_required]", count: 0
    assert page.has_content? "MFA is required for this organization's gems. This can't be turned off."
  end

  test "owner cannot turn the requirement off" do
    enable_mfa(@user)
    organization = create(:organization, owners: [@user], mfa_required: true)

    patch organization_path(organization), params: {
      organization: { name: organization.name, mfa_required: "0" }
    }

    assert_response :unprocessable_content
    assert_predicate organization.reload, :mfa_required?
    assert page.has_content? "cannot be turned off once enabled"
    assert_select "[data-testid=organization-mfa-required][disabled][checked]"
  end

  test "renaming while on keeps it on" do
    enable_mfa(@user)
    organization = create(:organization, owners: [@user], mfa_required: true)

    patch organization_path(organization), params: { organization: { name: "New Name" } }

    assert_redirected_to organization_path(organization)
    assert_equal "New Name", organization.reload.name
    assert_predicate organization, :mfa_required?
  end

  test "saving with the box unchecked while off keeps it off" do
    organization = create(:organization, owners: [@user])

    patch organization_path(organization), params: {
      organization: { name: "New Name", mfa_required: "0" }
    }

    assert_redirected_to organization_path(organization)
    refute_predicate organization.reload, :mfa_required?
  end

  test "admin member cannot change the requirement" do
    organization = create(:organization, owners: [create(:user)], admins: [@user])

    patch organization_path(organization), params: {
      organization: { name: organization.name, mfa_required: "1" }
    }

    assert_response :forbidden
    refute_predicate organization.reload, :mfa_required?
  end

  test "owner without MFA cannot turn on the mfa requirement" do
    organization = create(:organization, owners: [@user], name: "Arrakis")

    patch organization_path(organization), params: {
      organization: { name: "New Name", mfa_required: "1" }
    }

    assert_response :unprocessable_content
    assert page.has_content? "MFA requirement can only be turned on after you enable MFA on your account"
    refute_predicate organization.reload, :mfa_required?
    assert_equal "Arrakis", organization.name
  end

  test "owner without MFA cannot turn on the mfa requirement with another truthy value" do
    organization = create(:organization, owners: [@user], name: "Arrakis")

    %w[true on t].each do |truthy|
      patch organization_path(organization), params: {
        organization: { name: "New Name", mfa_required: truthy }
      }

      assert_response :unprocessable_content
      assert page.has_content? "MFA requirement can only be turned on after you enable MFA on your account"
      refute_predicate organization.reload, :mfa_required?
      assert_equal "Arrakis", organization.name
    end
  end

  test "signed out visitor is sent to sign in from the settings of an organization that requires MFA" do
    organization = create(:organization, mfa_required: true, name: "Arrakis")
    delete sign_out_path

    get edit_organization_path(organization)

    assert_redirected_to sign_in_path

    patch organization_path(organization), params: { organization: { name: "New Name" } }

    assert_redirected_to sign_in_path
    assert_equal "Arrakis", organization.reload.name
  end

  test "member without MFA who cannot manage settings is forbidden rather than asked for MFA" do
    organization = create(:organization, owners: [create(:user)], admins: [@user], mfa_required: true, name: "Arrakis")

    get edit_organization_path(organization)

    assert_response :forbidden
    assert_nil flash[:alert_html]

    patch organization_path(organization), params: { organization: { name: "New Name" } }

    assert_response :forbidden
    assert_nil flash[:alert_html]
    assert_equal "Arrakis", organization.reload.name
  end

  test "non-member without MFA is forbidden from the settings of an organization that requires MFA" do
    organization = create(:organization, owners: [create(:user)], mfa_required: true, name: "Arrakis")

    patch organization_path(organization), params: { organization: { name: "New Name" } }

    assert_response :forbidden
    assert_nil flash[:alert_html]
    assert_equal "Arrakis", organization.reload.name
  end

  test "owner without MFA can still rename an organization that does not require MFA" do
    organization = create(:organization, owners: [@user])

    patch organization_path(organization), params: { organization: { name: "New Name", mfa_required: "0" } }

    assert_redirected_to organization_path(organization)
    assert_equal "New Name", organization.reload.name
  end

  test "owner without MFA is redirected away from the settings of an organization that requires MFA" do
    organization = create(:organization, owners: [@user], mfa_required: true)

    get edit_organization_path(organization)

    assert_redirected_to organization_path(organization)
    assert_equal "This organization requires MFA. <a href=\"/settings/edit\">Enable MFA on your account</a> to change its settings.",
                 flash[:alert_html]
  end

  test "owner without MFA sees a link to set up MFA after being redirected from the settings" do
    organization = create(:organization, owners: [@user], mfa_required: true)

    get edit_organization_path(organization)
    follow_redirect!

    assert_select "#flash_alert_html a[href=?]", edit_settings_path, text: "Enable MFA on your account"
  end

  test "owner without MFA cannot update an organization that requires MFA" do
    organization = create(:organization, owners: [@user], mfa_required: true, name: "Arrakis")

    patch organization_path(organization), params: { organization: { name: "New Name" } }

    assert_redirected_to organization_path(organization)
    assert_equal "This organization requires MFA. <a href=\"/settings/edit\">Enable MFA on your account</a> to change its settings.",
                 flash[:alert_html]
    assert_equal "Arrakis", organization.reload.name
    assert_predicate organization, :mfa_required?
  end

  private

  def enable_mfa(user)
    user.update!(totp_seed: "123abc", mfa_level: :ui_and_api)
  end
end
