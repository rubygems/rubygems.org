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

  test "should re-render the settings page as unprocessable when the display name is invalid" do
    organization = create(:organization, owners: [@user], name: "Old Name")

    patch organization_path(organization), params: {
      organization: { name: "" }
    }

    assert_response :unprocessable_content
    assert_select "form[action=?]", organization_path(organization)
    assert_equal "Old Name", organization.reload.name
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
end
