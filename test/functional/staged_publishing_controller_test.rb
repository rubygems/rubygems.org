# frozen_string_literal: true

require "test_helper"

class StagedPublishingControllerTest < ActionController::TestCase
  context "when logged in and verified" do
    setup do
      enable_feature(FeatureFlag::STAGED_PUBLISHING)
      @user = create(:user)
      @rubygem = create(:rubygem, name: "held-ui", number: "1.0.0", owners: [@user])
      verified_sign_in_as(@user)
    end

    teardown do
      session[:verification] = nil
      session[:verified_user] = nil
    end

    context "on GET to show" do
      should "render for an owner" do
        get :show, params: { rubygem_id: @rubygem.name }

        assert_response :success
        assert page.has_content?("Staged publishing")
      end

      should "render for a maintainer" do
        maintainer = create(:user)
        create(:ownership, user: maintainer, rubygem: @rubygem, role: :maintainer)
        verified_sign_in_as(maintainer)

        get :show, params: { rubygem_id: @rubygem.name }

        assert_response :success
      end

      should "redirect a stranger to the gem page" do
        stranger = create(:user)
        verified_sign_in_as(stranger)

        get :show, params: { rubygem_id: @rubygem.name }

        assert_redirected_to rubygem_path(@rubygem.slug)
      end
    end

    context "on PATCH to update" do
      should "enable staged publishing for a published gem" do
        patch :update, params: { rubygem_id: @rubygem.name, enabled: "true" }

        assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
        assert @rubygem.reload.staged_publishing
      end

      should "refuse enable when the gem has never been published" do
        unpublished = create(:rubygem, name: "never-shipped", owners: [@user])

        patch :update, params: { rubygem_id: unpublished.name, enabled: "true" }

        assert_redirected_to rubygem_staged_publishing_path(unpublished.slug)
        refute unpublished.reload.staged_publishing
        assert_equal I18n.t("staged_publishing.update.never_published"), flash[:alert]
      end

      should "disable staged publishing" do
        @rubygem.update!(staged_publishing: true)

        patch :update, params: { rubygem_id: @rubygem.name, enabled: "false" }

        assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
        refute @rubygem.reload.staged_publishing
      end

      should "refuse enable when the feature flag is off" do
        disable_feature(FeatureFlag::STAGED_PUBLISHING)
        begin
          patch :update, params: { rubygem_id: @rubygem.name, enabled: "true" }

          assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
          refute @rubygem.reload.staged_publishing
          assert_equal I18n.t("staged_publishing.update.unavailable"), flash[:alert]
        ensure
          enable_feature(FeatureFlag::STAGED_PUBLISHING)
        end
      end

      should "refuse enable for a stranger" do
        stranger = create(:user)
        verified_sign_in_as(stranger)

        patch :update, params: { rubygem_id: @rubygem.name, enabled: "true" }

        assert_redirected_to rubygem_path(@rubygem.slug)
        refute @rubygem.reload.staged_publishing
      end

      should "disable when the feature flag is off" do
        @rubygem.update!(staged_publishing: true)

        disable_feature(FeatureFlag::STAGED_PUBLISHING)
        begin
          patch :update, params: { rubygem_id: @rubygem.name, enabled: "false" }

          assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
          refute @rubygem.reload.staged_publishing
        ensure
          enable_feature(FeatureFlag::STAGED_PUBLISHING)
        end
      end
    end
  end

  context "when logged in and unverified" do
    setup do
      enable_feature(FeatureFlag::STAGED_PUBLISHING)
      @user = create(:user)
      @rubygem = create(:rubygem, name: "held-unverified", number: "1.0.0", owners: [@user])
      sign_in_as(@user)
    end

    should "redirect show to session verify" do
      get :show, params: { rubygem_id: @rubygem.name }

      assert_redirected_to verify_session_path
    end

    should "not change the flag without verification" do
      patch :update, params: { rubygem_id: @rubygem.name, enabled: "true" }

      assert_redirected_to verify_session_path
      refute @rubygem.reload.staged_publishing
    end
  end
end
