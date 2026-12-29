# frozen_string_literal: true

require "test_helper"

class Api::V1::StagedPublishingControllerTest < ActionController::TestCase
  setup do
    enable_feature(FeatureFlag::STAGED_PUBLISHING)
    @owner = create(:user)
    @owner.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
    @rubygem = create(:rubygem, owners: [@owner])
    @api_key = create(:api_key, owner: @owner, key: "approve-key", scopes: %i[approve_rubygem])
    @request.env["HTTP_AUTHORIZATION"] = "approve-key"
    @request.env["HTTP_OTP"] = ROTP::TOTP.new(@owner.totp_seed).now
  end

  context "on PATCH to update" do
    should "enable staged publishing for a published gem" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")

      patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

      assert_response :success
      assert @rubygem.reload.staged_publishing
    end

    should "enable staged publishing when every version is yanked" do
      create(:version, :yanked, rubygem: @rubygem, number: "1.0.0", status: "yanked")

      patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

      assert_response :success
      assert @rubygem.reload.staged_publishing
    end

    should "enable staged publishing when the only record is a deletion" do
      Deletion.insert!({ rubygem: @rubygem.name, number: "1.0.0", platform: "ruby", created_at: Time.now.utc, updated_at: Time.now.utc })

      patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

      assert_response :success
      assert @rubygem.reload.staged_publishing
    end

    should "leave the flag false for a gem that has never been published" do
      patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

      assert_response :unprocessable_content
      refute @rubygem.reload.staged_publishing
    end

    should "refuse a user who does not own the gem" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")
      stranger = create(:user)
      stranger.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
      create(:api_key, owner: stranger, key: "stranger-key", scopes: %i[approve_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "stranger-key"
      @request.env["HTTP_OTP"] = ROTP::TOTP.new(stranger.totp_seed).now

      patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

      assert_response :forbidden
      refute @rubygem.reload.staged_publishing
    end

    should "refuse a key scoped to another gem" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")
      other = create(:rubygem, owners: [@owner])
      create(:api_key, owner: @owner, key: "other-gem-key", scopes: %i[approve_rubygem], rubygem: other)
      @request.env["HTTP_AUTHORIZATION"] = "other-gem-key"

      patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

      assert_response :forbidden
      refute @rubygem.reload.staged_publishing
    end

    should "refuse a push scope and a yank scope" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")

      %w[push-key yank-key].zip(%i[push_rubygem yank_rubygem]).each do |key, scope|
        create(:api_key, owner: @owner, key:, scopes: [scope])
        @request.env["HTTP_AUTHORIZATION"] = key

        patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

        assert_response :forbidden
        refute @rubygem.reload.staged_publishing
      end
    end

    should "refuse a trusted publisher key and an OIDC role key without an OTP" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")
      @request.env["HTTP_OTP"] = nil

      create(:api_key, :trusted_publisher, key: "publisher-key", scopes: %i[approve_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "publisher-key"
      patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

      assert_response :forbidden
      refute @rubygem.reload.staged_publishing

      role_key = create(:api_key, owner: @owner, key: "role-key", scopes: %i[approve_rubygem])
      create(:oidc_id_token, api_key: role_key, api_key_role: create(:oidc_api_key_role, user: @owner))
      @request.env["HTTP_AUTHORIZATION"] = "role-key"
      patch :update, params: { rubygem_id: @rubygem.name, enabled: false }

      assert_response :forbidden
      refute @rubygem.reload.staged_publishing
    end

    should "refuse to disable staged publishing with a key that can push" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")
      @rubygem.update!(staged_publishing: true)
      create(:api_key, owner: @owner, key: "pusher-key", scopes: %i[approve_rubygem push_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "pusher-key"

      patch :update, params: { rubygem_id: @rubygem.name, enabled: false }

      assert_response :forbidden
      assert @rubygem.reload.staged_publishing
    end

    should "refuse enable when the gem requires MFA and the owner has MFA disabled" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published",
                       metadata: { "rubygems_mfa_required" => "true" })
      @owner.disable_totp!

      patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

      assert_response :forbidden
      assert_includes response.body, I18n.t("multifactor_auths.api.mfa_required")
      refute @rubygem.reload.staged_publishing
    end

    should "allow an owner who has not enabled MFA" do
      owner = create(:user)
      rubygem = create(:rubygem, owners: [owner])
      create(:version, rubygem:, number: "1.0.0", status: "published")
      create(:api_key, owner:, key: "plain-key", scopes: %i[approve_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "plain-key"
      @request.env["HTTP_OTP"] = nil

      patch :update, params: { rubygem_id: rubygem.name, enabled: true }

      assert_response :success
      assert rubygem.reload.staged_publishing
    end

    should "refuse to disable staged publishing with the key that uploaded the staged version" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")
      pusher = create(:api_key, owner: @owner, key: "pusher-key", scopes: %i[approve_rubygem push_rubygem])
      create(:version, rubygem: @rubygem, number: "1.0.1", indexed: false, status: "staged", pusher_api_key: pusher)
      @rubygem.update!(staged_publishing: true)
      @request.env["HTTP_AUTHORIZATION"] = "pusher-key"

      patch :update, params: { rubygem_id: @rubygem.name, enabled: false }

      assert_response :forbidden
      assert @rubygem.reload.staged_publishing
    end

    should "disable staged publishing with another owner key" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")
      pusher = create(:api_key, owner: @owner, key: "pusher-key", scopes: %i[push_rubygem])
      create(:version, rubygem: @rubygem, number: "1.0.1", indexed: false, status: "staged", pusher_api_key: pusher)
      @rubygem.update!(staged_publishing: true)

      patch :update, params: { rubygem_id: @rubygem.name, enabled: false }

      assert_response :success
      refute @rubygem.reload.staged_publishing
    end

    should "keep the flag when the OTP is wrong" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")
      @request.env["HTTP_OTP"] = "000000"

      patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

      assert_response :unauthorized
      refute @rubygem.reload.staged_publishing
    end

    should "refuse enable when the feature flag is off" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")

      disable_feature(FeatureFlag::STAGED_PUBLISHING)
      begin
        patch :update, params: { rubygem_id: @rubygem.name, enabled: true }

        assert_response :forbidden
        assert_equal "Staged publishing is not available.", response.body
        refute @rubygem.reload.staged_publishing
      ensure
        enable_feature(FeatureFlag::STAGED_PUBLISHING)
      end
    end

    should "disable when the feature flag is off" do
      create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")
      @rubygem.update!(staged_publishing: true)

      disable_feature(FeatureFlag::STAGED_PUBLISHING)
      begin
        patch :update, params: { rubygem_id: @rubygem.name, enabled: false }

        assert_response :success
        refute @rubygem.reload.staged_publishing
      ensure
        enable_feature(FeatureFlag::STAGED_PUBLISHING)
      end
    end
  end
end
