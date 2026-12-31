# frozen_string_literal: true

require "test_helper"

class StagedPublish::PublishTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  should "keep public bytes and leave the version pushing when after-write fails" do
    version = staged_version_whose_publish_raises

    report = assert_error_reported(RuntimeError) do
      staged_publish = StagedPublish::Publish.new(version)

      refute staged_publish.call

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
      staged_publish = StagedPublish::Publish.new(version)

      refute staged_publish.call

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

    staged_publish = StagedPublish::Publish.new(version)

    assert_error_reported(RubygemFs::S3::DeleteError) do
      refute staged_publish.call
    end
    version.reload

    assert_equal 500, staged_publish.code
    assert_equal "pushing", version.status
    refute_predicate version, :indexed
    assert_equal "gem-bytes", RubygemFs.instance.get(version.gem_storage_key)
  end

  should "return published when Fastly purge fails after the version is committed" do
    setup_rstuf
    version = staged_version_ready_to_publish
    Fastly.stubs(:purge).raises("fastly down")
    staged_publish = StagedPublish::Publish.new(version)

    GemCachePurger.expects(:call).with(version.rubygem.name)
    assert_enqueued_with(job: FastlyPurgeJob, args: [path: version.gem_storage_key, soft: false]) do
      assert_enqueued_with(job: FastlyPurgeJob, args: [path: version.spec_storage_key, soft: false]) do
        assert_enqueued_with(job: Rstuf::AddJob, args: [version:]) do
          assert staged_publish.call
        end
      end
    end
    version.reload

    assert_equal 200, staged_publish.code
    assert_equal "published", version.status
    assert_predicate version, :indexed
  ensure
    teardown_rstuf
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
