# frozen_string_literal: true

require "test_helper"

class RemoveStagedPublicKeysJobTest < ActiveJob::TestCase
  setup do
    RubygemFs.mock!
  end

  test "deletes leftover public keys while the version is still staged" do
    version = create(:version, indexed: false, status: "staged", yanked_at: nil)
    RubygemFs.instance.store(version.gem_storage_key, "public-gem")
    RubygemFs.instance.store(version.spec_storage_key, "public-spec")

    RemoveStagedPublicKeysJob.perform_now(version:)

    assert_equal "staged", version.reload.status
    assert_nil RubygemFs.instance.get(version.gem_storage_key)
    assert_nil RubygemFs.instance.get(version.spec_storage_key)
  end

  test "leaves public keys when the version is already published" do
    version = create(:version)
    RubygemFs.instance.store(version.gem_storage_key, "published-gem")
    RubygemFs.instance.store(version.spec_storage_key, "published-spec")

    RemoveStagedPublicKeysJob.perform_now(version:)

    assert_equal "published-gem", RubygemFs.instance.get(version.gem_storage_key)
    assert_equal "published-spec", RubygemFs.instance.get(version.spec_storage_key)
  end
end
