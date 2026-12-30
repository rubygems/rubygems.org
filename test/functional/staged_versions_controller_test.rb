# frozen_string_literal: true

require "test_helper"

class StagedVersionsControllerTest < ActionController::TestCase
  include ActiveJob::TestHelper

  HELD_GEM = "held-ui-bytes"
  HELD_SPEC = "held-ui-spec"

  setup do
    RubygemFs.mock!
    @owner = create(:user)
    @rubygem = create(:rubygem, name: "held-ui-actions", owners: [@owner], staged_publishing: true)
    create(:version, rubygem: @rubygem, number: "1.0.0", status: "published")
    @pusher = create(:api_key, owner: @owner, key: "ui-pusher-key", scopes: %i[push_rubygem])
    @version = stage_held_version
    verified_sign_in_as(@owner)
    setup_rstuf
  end

  teardown do
    session[:verification] = nil
    session[:verified_user] = nil
    teardown_rstuf
  end

  context "on GET to show" do
    should "download the staged gem" do
      get :show, params: version_params

      assert_response :success
      assert_equal HELD_GEM, response.body
      assert_equal "attachment", response.headers["Content-Disposition"].split(";").first
    end

    should "redirect when the staged gem bytes are missing" do
      RubygemFs.instance.remove(@version.staged_gem_storage_key)

      get :show, params: version_params

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_equal I18n.t("staged_versions.missing"), flash[:alert]
      assert_still_staged
    end

    should "redirect when the number is published or missing" do
      get :show, params: { rubygem_id: @rubygem.name, number: "1.0.0" }

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_equal I18n.t("staged_versions.not_staged"), flash[:alert]

      get :show, params: { rubygem_id: @rubygem.name, number: "9.9.9" }

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_equal I18n.t("staged_versions.missing_version", number: "9.9.9"), flash[:alert]
      assert_still_staged
    end
  end

  context "on GET to show when a stranger is verified" do
    setup do
      stranger = create(:user)
      verified_sign_in_as(stranger)
    end

    should "refuse the download" do
      get :show, params: version_params

      assert_redirected_to rubygem_path(@rubygem.slug)
      refute_equal HELD_GEM, response.body
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_still_staged
    end
  end

  context "on POST to approve" do
    should "publish the staged version" do
      assert_enqueued_jobs 1, only: Rstuf::AddJob do
        post :approve, params: version_params
      end

      assert_redirected_to rubygem_path(@rubygem.slug)
      @version.reload

      assert_equal "published", @version.status
      assert_predicate @version, :indexed
      assert_equal @version.sha256, Digest::SHA2.base64digest(RubygemFs.instance.get("gems/#{@version.gem_file_name}"))
      assert_nil RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_nil RubygemFs.instance.get(@version.staged_spec_storage_key)
    end

    should "leave the version staged when bytes differ" do
      RubygemFs.instance.store(@version.staged_gem_storage_key, "tampered", public_acl: false)

      assert_no_enqueued_jobs only: Rstuf::AddJob do
        post :approve, params: version_params
      end

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_still_staged
    end

    should "leave the version staged when the stored spec differs" do
      RubygemFs.instance.store(@version.staged_spec_storage_key, "tampered-spec", public_acl: false)

      assert_no_enqueued_jobs only: Rstuf::AddJob do
        post :approve, params: version_params
      end

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_equal I18n.t("staged_versions.mismatch"), flash[:alert]
      assert_still_staged
      assert_nil RubygemFs.instance.get(@version.spec_storage_key)
    end

    should "leave the version staged when publishing fails" do
      Version.any_instance.stubs(:update!).raises(ActiveRecord::ActiveRecordError)

      assert_no_enqueued_jobs only: Rstuf::AddJob do
        post :approve, params: version_params
      end

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_equal I18n.t("staged_versions.failed"), flash[:alert]
      assert_still_staged
    end

    should "refuse approve when the gem requires MFA and the owner has MFA disabled" do
      @rubygem.versions.find_by!(number: "1.0.0").update!(metadata: { "rubygems_mfa_required" => "true" })

      assert_no_enqueued_jobs only: Rstuf::AddJob do
        post :approve, params: version_params
      end

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_equal I18n.t("staged_publishing.mfa_required"), flash[:alert]
      assert_still_staged
    end

    should "redirect when publishing finds the version is no longer staged" do
      StagedPublish::Publish.any_instance.stubs(:call).returns(false)
      StagedPublish::Publish.any_instance.stubs(:message).returns(I18n.t("staged_versions.not_staged"))

      post :approve, params: version_params

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_equal I18n.t("staged_versions.not_staged"), flash[:alert]
      assert_still_staged
    end
  end

  context "on DELETE to reject" do
    should "delete the staged version without a yank" do
      delete :reject, params: version_params

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_nil @rubygem.versions.find_by(number: "2.0.0")
      assert_equal 0, Deletion.where(rubygem: @rubygem.name, number: "2.0.0").count
    end

    should "redirect when discard finds the version is no longer staged" do
      StagedPublish::Discard.any_instance.stubs(:call).returns(false)
      StagedPublish::Discard.any_instance.stubs(:message).returns(I18n.t("staged_versions.not_staged"))

      delete :reject, params: version_params

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_equal I18n.t("staged_versions.not_staged"), flash[:alert]
      assert_still_staged
    end

    should "refuse reject when the gem requires MFA and the owner has MFA disabled" do
      @rubygem.versions.find_by!(number: "1.0.0").update!(metadata: { "rubygems_mfa_required" => "true" })

      delete :reject, params: version_params

      assert_redirected_to rubygem_staged_publishing_path(@rubygem.slug)
      assert_equal I18n.t("staged_publishing.mfa_required"), flash[:alert]
      assert_held_staged_bytes
      assert_still_staged
    end
  end

  context "when unverified" do
    setup do
      session[:verification] = nil
      session[:verified_user] = nil
      sign_in_as(@owner)
    end

    should "not publish without verification" do
      assert_no_enqueued_jobs only: Rstuf::AddJob do
        post :approve, params: version_params
      end

      assert_redirected_to verify_session_path
      assert_still_staged
    end

    should "not download without verification" do
      get :show, params: version_params

      assert_redirected_to verify_session_path
      refute_equal HELD_GEM, response.body
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_still_staged
    end

    should "not reject without verification" do
      delete :reject, params: version_params

      assert_redirected_to verify_session_path
      assert_held_staged_bytes
      assert_still_staged
    end
  end

  context "when a stranger is verified" do
    setup do
      stranger = create(:user)
      verified_sign_in_as(stranger)
    end

    should "refuse approve" do
      assert_no_enqueued_jobs only: Rstuf::AddJob do
        post :approve, params: version_params
      end

      assert_redirected_to rubygem_path(@rubygem.slug)
      assert_still_staged
    end

    should "refuse reject" do
      delete :reject, params: version_params

      assert_redirected_to rubygem_path(@rubygem.slug)
      assert_held_staged_bytes
      assert_still_staged
    end

    should "refuse staged, published, and missing numbers the same way" do
      get :show, params: version_params
      staged_redirect = [response.status, response.location, flash[:alert]]

      get :show, params: { rubygem_id: @rubygem.name, number: "1.0.0" }
      published_redirect = [response.status, response.location, flash[:alert]]

      get :show, params: { rubygem_id: @rubygem.name, number: "9.9.9" }
      missing_redirect = [response.status, response.location, flash[:alert]]

      assert_equal staged_redirect, published_redirect
      assert_equal staged_redirect, missing_redirect
      refute_equal HELD_GEM, response.body
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_still_staged
    end
  end

  context "when signed out" do
    setup do
      @controller.send(:sign_out)
      session.clear
    end

    should "send staged, published, and missing numbers to sign in" do
      get :show, params: version_params
      staged_redirect = [response.status, response.location, flash[:alert]]

      get :show, params: { rubygem_id: @rubygem.name, number: "1.0.0" }
      published_redirect = [response.status, response.location, flash[:alert]]

      get :show, params: { rubygem_id: @rubygem.name, number: "9.9.9" }
      missing_redirect = [response.status, response.location, flash[:alert]]

      assert_redirected_to sign_in_path
      assert_equal staged_redirect, published_redirect
      assert_equal staged_redirect, missing_redirect
      refute_equal HELD_GEM, response.body
      assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
      assert_still_staged
    end

    should "send reject to sign in" do
      delete :reject, params: version_params

      assert_redirected_to sign_in_path
      assert_held_staged_bytes
      assert_still_staged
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

  def assert_still_staged
    @version.reload

    assert_equal "staged", @version.status
    refute_predicate @version, :indexed
    assert_nil RubygemFs.instance.get("gems/#{@version.gem_file_name}")
    assert_nil RubygemFs.instance.get("quick/Marshal.4.8/#{@version.full_name}.gemspec.rz")
  end

  def assert_held_staged_bytes
    assert_equal HELD_GEM, RubygemFs.instance.get(@version.staged_gem_storage_key)
    assert_equal HELD_SPEC, RubygemFs.instance.get(@version.staged_spec_storage_key)
  end
end
