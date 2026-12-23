# frozen_string_literal: true

require "test_helper"

class StagedPublishTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  should "roll back a publish that fails after the row is marked published" do
    RubygemFs.mock!
    version = create(:version, indexed: false, status: "staged", yanked_at: nil)
    body = "gem-bytes"
    spec = "spec-bytes"
    version.update_columns(
      sha256: Digest::SHA2.base64digest(body),
      spec_sha256: Digest::SHA2.base64digest(spec)
    )
    RubygemFs.instance.store(version.staged_gem_storage_key, body)
    RubygemFs.instance.store(version.staged_spec_storage_key, spec)
    AfterVersionWriteJob.any_instance.stubs(:perform).with do |version:|
      version.update!(indexed: true, status: Version::PUBLISHED, published_at: Time.now.utc)
      raise "disk full"
    end

    report = assert_error_reported(RuntimeError) do
      staged_publish = StagedPublish.new(version)

      refute staged_publish.publish

      assert_equal 500, staged_publish.code
    end
    version.reload

    assert_equal "disk full", report.error.message
    assert_predicate report, :handled?
    assert_equal "staged", version.status
    refute_predicate version, :indexed
    assert_nil RubygemFs.instance.get(version.gem_storage_key)
    assert_nil RubygemFs.instance.get(version.spec_storage_key)
  end

  should "keep public bytes when another publish wins before cleanup" do
    version = staged_version_whose_publish_raises
    reloads = 0
    original_reload = version.method(:reload)
    version.define_singleton_method(:reload) do |*args, **kwargs|
      reloads += 1
      update_columns(indexed: true, status: "published", published_at: Time.current) if reloads > 1
      original_reload.call(*args, **kwargs)
    end

    assert_error_reported(RuntimeError) do
      staged_publish = StagedPublish.new(version)

      refute staged_publish.publish

      assert_equal 500, staged_publish.code
    end

    assert_equal "gem-bytes", RubygemFs.instance.get(version.gem_storage_key)
    assert_equal "spec-bytes", RubygemFs.instance.get(version.spec_storage_key)
    assert_equal "published", version.reload.status
  end

  should "return failed and retry public-key cleanup when delete fails" do
    version = staged_version_whose_publish_raises
    RubygemFs.instance.stubs(:remove).raises(RubygemFs::S3::DeleteError, "failed to delete gems/gem")

    reports = capture_error_reports do
      staged_publish = StagedPublish.new(version)

      refute staged_publish.publish

      assert_equal 500, staged_publish.code
    end
    version.reload

    assert_equal 2, reports.size
    assert_equal "staged", version.status
    refute_predicate version, :indexed
    assert_equal "gem-bytes", RubygemFs.instance.get(version.gem_storage_key)
    assert_equal "spec-bytes", RubygemFs.instance.get(version.spec_storage_key)
    assert_enqueued_with job: RemoveStagedPublicKeysJob, args: [version:]
  end

  should "skip deleting public bytes when the staged row is already gone" do
    version = staged_version_whose_publish_raises
    reloads = 0
    original_reload = version.method(:reload)
    version.define_singleton_method(:reload) do |*args, **kwargs|
      reloads += 1
      raise ActiveRecord::RecordNotFound if reloads > 1

      original_reload.call(*args, **kwargs)
    end

    assert_error_reported(RuntimeError) do
      staged_publish = StagedPublish.new(version)

      refute staged_publish.publish

      assert_equal 500, staged_publish.code
    end

    assert_equal "gem-bytes", RubygemFs.instance.get(version.gem_storage_key)
    assert_equal "spec-bytes", RubygemFs.instance.get(version.spec_storage_key)
  end

  should "keep the row when discarding a staged version fails to delete storage" do
    version = create(:version, indexed: false, status: "staged", yanked_at: nil)
    RubygemFs.instance.stubs(:remove).raises(RubygemFs::S3::DeleteError, "failed to delete staged/gem")

    assert_raises(RubygemFs::S3::DeleteError) { StagedPublish.new(version).discard }

    assert_equal "staged", version.reload.status
  end

  should "leave a published version in place when discard is requested" do
    version = create(:version, status: "published")

    staged_publish = StagedPublish.new(version)

    refute staged_publish.discard

    assert_equal 404, staged_publish.code
    assert_equal "published", version.reload.status
    assert_predicate version, :indexed
  end

  private

  def staged_version_whose_publish_raises
    RubygemFs.mock!
    version = create(:version, indexed: false, status: "staged", yanked_at: nil)
    body = "gem-bytes"
    spec = "spec-bytes"
    version.update_columns(
      sha256: Digest::SHA2.base64digest(body),
      spec_sha256: Digest::SHA2.base64digest(spec)
    )
    RubygemFs.instance.store(version.staged_gem_storage_key, body)
    RubygemFs.instance.store(version.staged_spec_storage_key, spec)
    AfterVersionWriteJob.any_instance.stubs(:perform).raises("disk full")
    version
  end
end
