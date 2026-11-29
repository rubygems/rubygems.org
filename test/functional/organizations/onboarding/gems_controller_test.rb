# frozen_string_literal: true

require "test_helper"

class Organizations::Onboarding::GemsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = create(:user, :mfa_enabled)
    @gem = create(:rubygem, owners: [@user])
    @organization_onboarding = create(
      :organization_onboarding,
      created_by: @user,
      status: :pending,
      organization_handle: "existing-name",
      organization_name: "Existing Name",
      rubygems: [] # assume a new organization will have no gems associated
    )

    FeatureFlag.enable_for_actor(FeatureFlag::ORGANIZATIONS, @user)
  end

  should "require feature flat enablement" do
    with_feature(FeatureFlag::ORGANIZATIONS, enabled: false, actor: @user) do
      get organization_onboarding_gems_path(as: @user)

      assert_response :not_found

      patch organization_onboarding_gems_path(as: @user), params: { organization_onboarding: { rubygems: [@gem.id] } }

      assert_response :not_found
    end
  end

  context "PATCH update" do
    should "save the selected gems and redirect to the next step" do
      patch organization_onboarding_gems_path(as: @user), params: { organization_onboarding: { rubygems: [@gem.id] } }

      assert_redirected_to organization_onboarding_users_path
      assert_equal [@gem.id], @organization_onboarding.reload.rubygems
    end

    should "allow selecting no additional gems" do
      patch organization_onboarding_gems_path(as: @user)

      assert_redirected_to organization_onboarding_users_path

      assert_empty @organization_onboarding.reload.rubygems
    end

    should "remove all gems if rubygems param is empty" do
      @organization_onboarding.update!(rubygems: [@gem.id])

      assert_equal [@gem.id], @organization_onboarding.reload.rubygems

      patch organization_onboarding_gems_path(as: @user), params: { organization_onboarding: { rubygems: [""] } }

      assert_redirected_to organization_onboarding_users_path
      assert_empty @organization_onboarding.reload.rubygems
    end

    should "invalidate unknown gems" do
      notmygem = create(:rubygem)
      patch organization_onboarding_gems_path(as: @user), params: { organization_onboarding: { rubygems: [notmygem.id] } }

      assert_response :unprocessable_content
      assert_empty @organization_onboarding.reload.rubygems
    end

    should "invalidate gems where the user only has an unconfirmed ownership" do
      pending_gem = create(:rubygem)
      create(:ownership, :unconfirmed, rubygem: pending_gem, user: @user)

      patch organization_onboarding_gems_path(as: @user), params: { organization_onboarding: { rubygems: [pending_gem.id] } }

      assert_response :unprocessable_content
      assert_empty @organization_onboarding.reload.rubygems
    end
  end
end
