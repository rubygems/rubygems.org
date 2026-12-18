# frozen_string_literal: true

require "test_helper"

class ExpireStagedVersionsJobTest < ActiveJob::TestCase
  setup do
    RubygemFs.mock!
    enable_feature(FeatureFlag::STAGED_PUBLISHING)
    @user = create(:user)
    @api_key = create(:api_key, owner: @user)
    @rubygem = create(:rubygem, name: "expire-gem", owners: [@user], staged_publishing: true)
    create(:version, rubygem: @rubygem, number: "1.0.0")
  end

  test "leaves a staged version younger than seven days" do
    version = staged_version("2.0.0", created_at: 6.days.ago)

    ExpireStagedVersionsJob.perform_now

    assert_equal "staged", version.reload.status
    assert_equal "held", RubygemFs.instance.get(version.staged_gem_storage_key)
  end

  test "destroys a staged version once it is seven days old and frees the number" do
    version = staged_version("2.0.0", created_at: 7.days.ago)
    RubygemFs.instance.store(version.gem_storage_key, "leftover-public")

    assert_no_enqueued_jobs only: Rstuf::RemoveJob do
      ExpireStagedVersionsJob.perform_now
    end

    assert_nil @rubygem.versions.find_by(number: "2.0.0")
    assert_nil RubygemFs.instance.get(version.staged_gem_storage_key)
    assert_nil RubygemFs.instance.get(version.staged_spec_storage_key)
    assert_nil RubygemFs.instance.get(version.gem_storage_key)
    assert_equal 0, Deletion.where(rubygem: "expire-gem", number: "2.0.0").count

    cutter = Pusher.new(@api_key, StringIO.new(build_gem(new_gemspec("expire-gem", "2.0.0", "Gemcutter", "ruby")).read))

    assert cutter.process
    assert_equal "staged", cutter.version.reload.status
  end

  test "leaves a pushing version and its public file" do
    version = create(
      :version,
      rubygem: @rubygem,
      number: "2.0.0",
      indexed: false,
      status: "pushing",
      yanked_at: nil,
      created_at: 8.days.ago
    )
    RubygemFs.instance.store(version.gem_storage_key, "public-bytes")

    ExpireStagedVersionsJob.perform_now

    assert_equal "pushing", version.reload.status
    assert_equal "public-bytes", RubygemFs.instance.get(version.gem_storage_key)
  end

  test "leaves a version that is already published" do
    version = create(:version, rubygem: @rubygem, number: "1.1.0", created_at: 8.days.ago)
    RubygemFs.instance.store(version.gem_storage_key, "published-bytes")

    ExpireStagedVersionsJob.perform_now

    assert_predicate version.reload, :indexed
    assert_equal "published-bytes", RubygemFs.instance.get(version.gem_storage_key)
  end

  private

  def staged_version(number, created_at:)
    version = create(
      :version,
      rubygem: @rubygem,
      number:,
      indexed: false,
      status: "staged",
      sha256: Digest::SHA2.base64digest("held"),
      spec_sha256: Digest::SHA2.base64digest("spec"),
      created_at:
    )
    RubygemFs.instance.store(version.staged_gem_storage_key, "held")
    RubygemFs.instance.store(version.staged_spec_storage_key, "spec")
    version
  end
end
