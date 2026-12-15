# frozen_string_literal: true

require "test_helper"

class Organizations::MembersTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create(:user, remember_token_expires_at: Gemcutter::REMEMBER_FOR.from_now)
    @maintainer = create(:user)
    @organization = create(:organization)

    @owner_membership = create(:membership, user: @owner, organization: @organization, role: "owner")
    @maintainer_membership = create(:membership, user: @maintainer, organization: @organization, role: "maintainer")
  end

  should "get index as a guest user" do
    get organization_memberships_path(@organization)

    assert_response :success
    assert_select "h1", text: "Members"
    assert_select "a", text: "Invite", count: 0
    assert_select "li a[href=?]", profile_path(@owner), text: @owner.handle
    assert_select "li a[href=?]", profile_path(@maintainer), text: @maintainer.handle
  end

  should "get index as an owner" do
    post session_path(session: { who: @owner.handle, password: PasswordHelpers::SECURE_TEST_PASSWORD })

    get organization_memberships_path(@organization)

    assert_response :success
    assert_select "h1", text: "Members"
    assert_select "a", text: "Invite", count: 1
    assert_select "li a[href=?]", edit_organization_membership_path(@organization, @owner_membership), text: /#{@owner.handle}.*owner/m
    assert_select "li a[href=?]", edit_organization_membership_path(@organization, @maintainer_membership), text: /#{@maintainer.handle}.*maintainer/m
  end

  should "flag members without MFA to a maintainer" do
    secured = create(:membership, organization: @organization, user: create(:user, :mfa_enabled))
    pending = create(:membership, :pending, organization: @organization, user: create(:user))
    post session_path(session: { who: @maintainer.handle, password: PasswordHelpers::SECURE_TEST_PASSWORD })

    get organization_memberships_path(@organization)

    assert_response :success
    assert_select "li a[href=?] [data-testid=member-mfa-status]",
      edit_organization_membership_path(@organization, secured), count: 0
    assert_select "li a[href=?] [data-testid=member-mfa-status]",
      edit_organization_membership_path(@organization, @maintainer_membership), text: "MFA disabled"
    assert_select "li a[href=?] [data-testid=member-mfa-status]",
      edit_organization_membership_path(@organization, pending), text: "MFA disabled"
  end

  should "not query per member when a maintainer lists members" do
    post session_path(session: { who: @maintainer.handle, password: PasswordHelpers::SECURE_TEST_PASSWORD })

    baseline = members_index_query_count
    create_list(:membership, 4, organization: @organization)

    assert_equal baseline, members_index_query_count
  end

  should "not show member MFA status to a guest" do
    get organization_memberships_path(@organization)

    assert_response :success
    assert_select "[data-testid=member-mfa-status]", count: 0
    refute_match(/MFA disabled/, response.body)
  end

  should "not show member MFA status to a signed-in non-member" do
    outsider = create(:user)
    post session_path(session: { who: outsider.handle, password: PasswordHelpers::SECURE_TEST_PASSWORD })

    get organization_memberships_path(@organization)

    assert_response :success
    assert_select "[data-testid=member-mfa-status]", count: 0
    refute_match(/MFA disabled/, response.body)
  end

  should "set public cache headers for unauthenticated requests" do
    get organization_memberships_path(@organization)

    assert_response :success
    assert_nil response.headers["Set-Cookie"]
    assert_includes response.headers["Cache-Control"], "public"
    assert_includes response.headers["Surrogate-Control"], "max-age=60"
    assert_equal "organization/#{@organization.handle}/members", response.headers["Surrogate-Key"]
  end

  should "not set public cache headers for authenticated users" do
    post session_path(session: { who: @owner.handle, password: PasswordHelpers::SECURE_TEST_PASSWORD })

    get organization_memberships_path(@organization)

    assert_response :success
    refute_includes response.headers["Cache-Control"], "public"
    assert_equal "max-age=0", response.headers["Surrogate-Control"]
  end

  private

  def members_index_query_count
    count = 0
    counter = ->(*, payload) { count += 1 unless %w[SCHEMA TRANSACTION].include?(payload[:name]) }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
      get organization_memberships_path(@organization)
    end

    assert_response :success
    count
  end
end
