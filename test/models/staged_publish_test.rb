# frozen_string_literal: true

require "test_helper"

class StagedPublishTest < ActiveSupport::TestCase
  should "keep public bytes and leave the version pushing when after-write fails" do
    version = staged_version_whose_publish_raises

    report = assert_error_reported(RuntimeError) do
      staged_publish = StagedPublish.new(version)

      refute staged_publish.publish

      assert_equal 500, staged_publish.code
    end
    version.reload

    assert_equal "disk full", report.error.message
    assert_predicate report, :handled?
    assert_equal "pushing", version.status
    refute_predicate version, :indexed
    assert_equal "gem-bytes", RubygemFs.instance.get(version.gem_storage_key)
    assert_equal "spec-bytes", RubygemFs.instance.get(version.spec_storage_key)
    assert_equal "gem-bytes", RubygemFs.instance.get(version.staged_gem_storage_key)
    assert_equal "spec-bytes", RubygemFs.instance.get(version.staged_spec_storage_key)
  end

  should "restore staged status without public objects when the public write fails" do
    version = staged_version_ready_to_publish
    RubygemFs.instance.stubs(:store).raises("s3 down")

    report = assert_error_reported(RuntimeError) do
      staged_publish = StagedPublish.new(version)

      refute staged_publish.publish

      assert_equal 500, staged_publish.code
    end
    version.reload

    assert_equal "s3 down", report.error.message
    assert_equal "staged", version.status
    refute_predicate version, :indexed
    assert_nil RubygemFs.instance.get(version.gem_storage_key)
    assert_nil RubygemFs.instance.get(version.spec_storage_key)
    assert_equal "gem-bytes", RubygemFs.instance.get(version.staged_gem_storage_key)
    assert_equal "spec-bytes", RubygemFs.instance.get(version.staged_spec_storage_key)
  end

  should "not return to staged when public-key cleanup after a failed write cannot delete" do
    version = staged_version_ready_to_publish
    fail_public_spec_write_after_gem_store
    RubygemFs.instance.stubs(:remove).raises(RubygemFs::S3::DeleteError, "failed to delete gems/gem")

    staged_publish = StagedPublish.new(version)

    assert_error_reported(RubygemFs::S3::DeleteError) do
      refute staged_publish.publish
    end
    version.reload

    assert_equal 500, staged_publish.code
    assert_equal "pushing", version.status
    refute_predicate version, :indexed
    assert_equal "gem-bytes", RubygemFs.instance.get(version.gem_storage_key)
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
    version = staged_version_ready_to_publish
    AfterVersionWriteJob.any_instance.stubs(:perform).raises("disk full")
    version
  end

  def staged_version_ready_to_publish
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
    version
  end

  def fail_public_spec_write_after_gem_store
    original_store = RubygemFs.instance.method(:store)
    RubygemFs.instance.define_singleton_method(:store) do |key, body, **kwargs|
      raise "spec upload failed" if key.end_with?(".gemspec.rz") && key.start_with?("quick/")

      original_store.call(key, body, **kwargs)
    end
  end
end
