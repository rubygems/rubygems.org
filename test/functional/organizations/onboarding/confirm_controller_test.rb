# frozen_string_literal: true

require "test_helper"

class Organizations::Onboarding::ConfirmControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = create(:user, remember_token_expires_at: Gemcutter::REMEMBER_FOR.from_now)
    post session_path(session: { who: @user.handle, password: PasswordHelpers::SECURE_TEST_PASSWORD })

    @collaborator = create(:user, :mfa_enabled)
    @rubygem = create(:rubygem, owners: [@user, @collaborator])

    @organization_onboarding = create(
      :organization_onboarding,
      created_by: @user,
      approved_invites: [user: @collaborator, role: "maintainer"]
    )

    @organization_onboarding.rubygems = [@rubygem]
    @organization_onboarding.save!

    FeatureFlag.enable_for_actor(FeatureFlag::ORGANIZATIONS, @user)
  end

  should "require feature flag enablement" do
    with_feature(FeatureFlag::ORGANIZATIONS, enabled: false, actor: @user) do
      get "/organizations/onboarding/confirm"

      assert_response :not_found

      patch "/organizations/onboarding/confirm"

      assert_response :not_found
    end
  end

  context "GET #edit" do
    should "to render the edit template" do
      get "/organizations/onboarding/confirm"

      assert_response :ok
    end
  end

  context "PATCH #update" do
    should "onboard the organization and render a success message" do
      patch "/organizations/onboarding/confirm"

      assert_redirected_to organization_path(@organization_onboarding.reload.organization)

      follow_redirect!

      assert page.has_content?("Organization onboarded successfully")

      assert_predicate @organization_onboarding.reload, :completed?
    end

    should "fail to onboard the organization and render an error message" do
      @conflicting_org = create(:organization, handle: @organization_onboarding.organization_handle)

      patch "/organizations/onboarding/confirm"

      assert page.has_content?("Onboarding error: Validation failed: Handle has already been taken")

      assert_predicate @organization_onboarding.reload, :failed?
      assert_nil @organization_onboarding.organization
    end

    should "fail to onboard a gem the user only has an unconfirmed ownership of" do
      pending_gem = create(:rubygem)
      pending_ownership = create(:ownership, :unconfirmed, rubygem: pending_gem, user: @user)
      @organization_onboarding.update_column(:rubygems, [@rubygem.id, pending_gem.id])

      assert_no_difference [-> { Organization.count }, -> { Membership.count }, -> { Ownership.count }] do
        patch "/organizations/onboarding/confirm"
      end

      assert_response :unprocessable_content
      assert_predicate @organization_onboarding.reload, :failed?
      assert_nil pending_gem.reload.organization
      assert_nil @rubygem.reload.organization
      assert_predicate pending_ownership.reload, :unconfirmed?
    end
  end
end
