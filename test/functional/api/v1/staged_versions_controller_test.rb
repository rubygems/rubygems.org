# frozen_string_literal: true

require "test_helper"

class Api::V1::StagedVersionsControllerTest < ActionController::TestCase
  include ActiveJob::TestHelper

  HELD_GEM = "held-bytes"
  HELD_SPEC = "held-spec"

  setup do
    RubygemFs.mock!
    enable_feature(FeatureFlag::STAGED_PUBLISHING)
    @owner = create(:user)
    @owner.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
    @rubygem = create(:rubygem, name: "held-approve", owners: [@owner], staged_publishing: true)
    create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")
    @pusher = create(:api_key, owner: @owner, key: "pusher-key", scopes: %i[push_rubygem])
    @api_key = create(:api_key, owner: @owner, key: "approve-key", scopes: %i[approve_rubygem])
    @request.env["HTTP_AUTHORIZATION"] = "approve-key"
    @request.env["HTTP_OTP"] = ROTP::TOTP.new(@owner.totp_seed).now
    create(:web_hook, rubygem: @rubygem, user: @owner)
    @version = stage_held_version
    setup_rstuf
  end

  teardown do
    teardown_rstuf
  end

  context "on POST to approve" do
    should "publish the stored bytes for another owner key" do
      assert_enqueued_jobs 1, only: Rstuf::AddJob do
        assert_enqueued_jobs 1, only: NotifyWebHookJob do
          post :approve, params: version_params
        end
      end

      assert_response :success
      @version.reload

      assert_equal "published", @version.status
      assert_predicate @version, :indexed
      assert_equal @version.sha256, Digest::SHA2.base64digest(RubygemFs.instance.get("gems/#{@version.gem_file_name}"))
      assert_equal @version.spec_sha256, Digest::SHA2.base64digest(RubygemFs.instance.get("quick/Marshal.4.8/#{@version.full_name}.gemspec.rz"))
      assert_nil RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_nil RubygemFs.instance.get(@version.staged_spec_storage_key)
      assert @version.gem_download
      assert_includes pushed_numbers, "2.0.0"
    end

    should "refuse the key that uploaded the version" do
      @version.update!(pusher_api_key: @api_key)

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :forbidden
      assert_still_staged
    end

    should "refuse approval when the gem requires MFA and the approver has MFA disabled" do
      @rubygem.versions.find_by!(number: "1.0.0").update!(metadata: { "rubygems_mfa_required" => "true" })
      @owner.disable_totp!

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :forbidden
      assert_includes response.body, I18n.t("multifactor_auths.api.mfa_required")
      assert_still_staged
    end

    should "refuse approval when the account requires MFA and the approver has only UI MFA" do
      GemDownload.increment(Rubygem::MFA_REQUIRED_THRESHOLD + 1, rubygem_id: @rubygem.id)
      @owner.enable_totp!(ROTP::Base32.random_base32, :ui_only)

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :forbidden
      assert_includes response.body, I18n.t("multifactor_auths.api.mfa_required_weak_level_enabled").chomp
      assert_still_staged
    end

    should "refuse a yank key" do
      create(:api_key, owner: @owner, key: "yank-key", scopes: %i[yank_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "yank-key"

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :forbidden
      assert_still_staged
    end

    should "refuse a trusted publisher and an OIDC role key without an OTP" do
      @request.env["HTTP_OTP"] = nil
      create(:api_key, :trusted_publisher, key: "publisher-key", scopes: %i[approve_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "publisher-key"

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :forbidden
      assert_still_staged

      role_key = create(:api_key, owner: @owner, key: "role-key", scopes: %i[approve_rubygem])
      create(:oidc_id_token, api_key: role_key, api_key_role: create(:oidc_api_key_role, user: @owner))
      @request.env["HTTP_AUTHORIZATION"] = "role-key"

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :forbidden
      assert_still_staged
    end

    should "leave the version staged when the stored bytes differ" do
      RubygemFs.instance.store("staged/#{@version.gem_file_name}", "tampered", public_acl: false)

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :unprocessable_content
      assert_still_staged
    end

    should "leave the version staged when the stored spec differs" do
      RubygemFs.instance.store(@version.staged_spec_storage_key, "tampered-spec", public_acl: false)

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :unprocessable_content
      assert_still_staged
    end

    should "leave the version staged when the staged spec is missing" do
      RubygemFs.instance.remove(@version.staged_spec_storage_key)

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :unprocessable_content
      assert_still_staged
    end

    should "refuse a user who does not own the gem" do
      stranger = create(:user)
      stranger.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
      create(:api_key, owner: stranger, key: "stranger-key", scopes: %i[approve_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "stranger-key"
      @request.env["HTTP_OTP"] = ROTP::TOTP.new(stranger.totp_seed).now

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :forbidden
      assert @rubygem.reload.staged_publishing
      assert_still_staged
    end

    should "refuse approval when the OTP is missing" do
      @request.env["HTTP_OTP"] = nil

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :unauthorized
      assert_still_staged
    end

    should "refuse approval when the OTP is wrong" do
      @request.env["HTTP_OTP"] = "000000"

      assert_no_publish do
        post :approve, params: version_params
      end

      assert_response :unauthorized
      assert_still_staged
    end

    should "delete the public copies when publishing is not saved" do
      Version.any_instance.stubs(:update!).raises(ActiveRecord::ActiveRecordError)

      post :approve, params: version_params

      assert_response :internal_server_error
      assert_still_staged
      assert RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_no_enqueued_jobs only: Rstuf::AddJob
    end

    should "refuse approval when the version is no longer staged" do
      StagedPublish::Publish.any_instance.stubs(:call).returns(false)
      StagedPublish::Publish.any_instance.stubs(:message).returns("This version is not staged.")
      StagedPublish::Publish.any_instance.stubs(:code).returns(404)

      post :approve, params: version_params

      assert_response :not_found
      assert_equal "This version is not staged.", response.body
      assert_still_staged
    end

    should "refuse approval for a published or missing number" do
      post :approve, params: { rubygem_id: @rubygem.name, number: "1.0.0" }

      assert_response :not_found
      assert_equal "This version is not staged.", response.body

      post :approve, params: { rubygem_id: @rubygem.name, number: "9.9.9" }

      assert_response :not_found
      assert_equal "The version 9.9.9 does not exist.", response.body
      assert_still_staged
    end
  end

  context "on GET to show" do
    should "return not found when the staged gem bytes are missing" do
      RubygemFs.instance.remove(@version.staged_gem_storage_key)

      get :show, params: version_params

      assert_response :not_found
      assert_equal "This staged version could not be found.", response.body
      assert_still_staged
    end

    should "send the staged bytes to the owner and to the uploading key" do
      get :show, params: version_params

      assert_response :success
      assert_equal HELD_GEM, response.body

      @request.env["HTTP_AUTHORIZATION"] = "pusher-key"
      get :show, params: version_params

      assert_response :success
      assert_equal HELD_GEM, response.body
      assert_nil RubygemFs.instance.get("gems/#{@version.gem_file_name}")
      assert_raises(ActionController::RoutingError) do
        ActionDispatch::Integration::Session.new(Rails.application).get("/gems/#{@version.gem_file_name}")
      end
    end

    should "refuse a trusted publisher" do
      create(:api_key, :trusted_publisher, key: "publisher-key", scopes: %i[push_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "publisher-key"
      @request.env["HTTP_OTP"] = nil

      get :show, params: version_params

      assert_response :forbidden
      assert_nil RubygemFs.instance.get("gems/#{@version.gem_file_name}")
    end

    should "refuse a key scoped to another gem" do
      other = create(:rubygem, owners: [@owner])
      create(:api_key, owner: @owner, key: "other-gem-key", scopes: %i[push_rubygem], rubygem: other)
      @request.env["HTTP_AUTHORIZATION"] = "other-gem-key"

      get :show, params: version_params

      assert_response :forbidden
      refute_equal HELD_GEM, response.body
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_nil RubygemFs.instance.get("gems/#{@version.gem_file_name}")
    end

    should "refuse a show_dashboard key" do
      create(:api_key, owner: @owner, key: "dashboard-key", scopes: %i[show_dashboard])
      @request.env["HTTP_AUTHORIZATION"] = "dashboard-key"

      get :show, params: version_params

      assert_response :forbidden
      refute_equal HELD_GEM, response.body
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_nil RubygemFs.instance.get("gems/#{@version.gem_file_name}")
    end

    should "refuse a non-owner with a push key" do
      stranger = create(:user)
      stranger.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
      create(:api_key, owner: stranger, key: "stranger-push-key", scopes: %i[push_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "stranger-push-key"
      @request.env["HTTP_OTP"] = ROTP::TOTP.new(stranger.totp_seed).now

      get :show, params: version_params

      assert_response :forbidden
      refute_equal HELD_GEM, response.body
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_still_staged
    end

    should "refuse download when the gem requires MFA and the owner has MFA disabled" do
      @rubygem.versions.find_by!(number: "1.0.0").update!(metadata: { "rubygems_mfa_required" => "true" })
      @owner.disable_totp!

      get :show, params: version_params

      assert_response :forbidden
      assert_includes response.body, I18n.t("multifactor_auths.api.mfa_required")
      refute_equal HELD_GEM, response.body
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_still_staged
    end

    should "refuse download when the OTP is missing" do
      @request.env["HTTP_OTP"] = nil

      get :show, params: version_params

      assert_response :unauthorized
      refute_equal HELD_GEM, response.body
      assert_still_staged
    end

    should "refuse download when the OTP is wrong" do
      @request.env["HTTP_OTP"] = "000000"

      get :show, params: version_params

      assert_response :unauthorized
      refute_equal HELD_GEM, response.body
      assert_still_staged
    end

    should "refuse a stranger the same way for staged, published, and missing numbers" do
      stranger = create(:user)
      stranger.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
      create(:api_key, owner: stranger, key: "stranger-download-key", scopes: %i[approve_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "stranger-download-key"
      @request.env["HTTP_OTP"] = ROTP::TOTP.new(stranger.totp_seed).now

      get :show, params: version_params
      staged_response = [response.status, response.body]

      get :show, params: { rubygem_id: @rubygem.name, number: "1.0.0" }
      published_response = [response.status, response.body]

      get :show, params: { rubygem_id: @rubygem.name, number: "9.9.9" }
      missing_response = [response.status, response.body]

      assert_response :forbidden
      assert_equal staged_response, published_response
      assert_equal staged_response, missing_response
      refute_equal HELD_GEM, response.body
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_still_staged
    end
  end

  context "on DELETE to reject" do
    should "refuse reject when the version is no longer staged" do
      StagedPublish::Discard.any_instance.stubs(:call).returns(false)
      StagedPublish::Discard.any_instance.stubs(:message).returns("This version is not staged.")
      StagedPublish::Discard.any_instance.stubs(:code).returns(404)

      delete :reject, params: version_params

      assert_response :not_found
      assert_equal "This version is not staged.", response.body
      assert_still_staged
    end

    should "delete the staged version and free the number" do
      RubygemFs.instance.store(@version.gem_storage_key, "leftover-public")

      assert_no_enqueued_jobs only: Rstuf::RemoveJob do
        delete :reject, params: version_params
      end

      assert_response :success
      assert_nil @rubygem.versions.find_by(number: "2.0.0")
      assert_nil RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_nil RubygemFs.instance.get(@version.staged_spec_storage_key)
      assert_nil RubygemFs.instance.get(@version.gem_storage_key)
      assert_equal 0, Deletion.where(rubygem: "held-approve", number: "2.0.0").count

      cutter = Pusher.new(@pusher, StringIO.new(build_gem(new_gemspec("held-approve", "2.0.0", "Gemcutter", "ruby")).read))

      assert cutter.process
      assert_equal "staged", cutter.version.reload.status
    end

    should "refuse the key that uploaded the version" do
      @version.update!(pusher_api_key: @api_key)

      delete :reject, params: version_params

      assert_response :forbidden
      assert_equal "The API key that uploaded a staged version cannot reject it.", response.body
      assert_still_staged
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
    end

    should "refuse a push key" do
      @request.env["HTTP_AUTHORIZATION"] = "pusher-key"

      delete :reject, params: version_params

      assert_response :forbidden
      assert_still_staged
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
    end

    should "refuse a yank key" do
      create(:api_key, owner: @owner, key: "yank-reject-key", scopes: %i[yank_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "yank-reject-key"

      delete :reject, params: version_params

      assert_response :forbidden
      assert_still_staged
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
    end

    should "refuse a user who does not own the gem" do
      stranger = create(:user)
      stranger.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
      create(:api_key, owner: stranger, key: "stranger-reject-key", scopes: %i[approve_rubygem])
      @request.env["HTTP_AUTHORIZATION"] = "stranger-reject-key"
      @request.env["HTTP_OTP"] = ROTP::TOTP.new(stranger.totp_seed).now

      delete :reject, params: version_params

      assert_response :forbidden
      assert_equal "You do not have permission to reject this staged version.", response.body
      assert_still_staged
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
    end
  end

  private

  def version_params
    { rubygem_id: @rubygem.name, number: @version.number }
  end

  def stage_held_version
    version = create(
      :version,
      rubygem: @rubygem,
      number: "2.0.0",
      indexed: false,
      status: "staged",
      pusher_api_key: @pusher,
      sha256: Digest::SHA2.base64digest(HELD_GEM),
      spec_sha256: Digest::SHA2.base64digest(HELD_SPEC)
    )
    RubygemFs.instance.store(version.staged_gem_storage_key, HELD_GEM, public_acl: false, checksum_sha256: version.sha256)
    RubygemFs.instance.store(
      version.staged_spec_storage_key,
      HELD_SPEC,
      public_acl: false,
      checksum_sha256: version.spec_sha256
    )
    version
  end

  def pushed_numbers
    @rubygem.events.where(tag: Events::RubygemEvent::VERSION_PUSHED).map { |event| event.additional.number }
  end

  def assert_still_staged
    @version.reload

    assert_equal "staged", @version.status
    refute_predicate @version, :indexed
    assert_nil RubygemFs.instance.get("gems/#{@version.gem_file_name}")
    assert_nil RubygemFs.instance.get("quick/Marshal.4.8/#{@version.full_name}.gemspec.rz")
  end

  def assert_no_publish(&)
    assert_no_enqueued_jobs only: Rstuf::AddJob do
      assert_no_enqueued_jobs only: NotifyWebHookJob, &
    end
  end
end
