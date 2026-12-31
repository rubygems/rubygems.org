# frozen_string_literal: true

require "test_helper"

class StagedPublish::DiscardTest < ActiveSupport::TestCase
  should "keep the row when discarding a staged version fails to delete storage" do
    version = create(:version, indexed: false, status: "staged", yanked_at: nil)
    RubygemFs.instance.stubs(:remove).raises(RubygemFs::S3::DeleteError, "failed to delete staged/gem")

    assert_raises(RubygemFs::S3::DeleteError) { StagedPublish::Discard.new(version).call }

    assert_equal "staged", version.reload.status
  end

  should "leave a published version in place when discard is requested" do
    version = create(:version, status: "published")

    staged_discard = StagedPublish::Discard.new(version)

    refute staged_discard.call

    assert_equal 404, staged_discard.code
    assert_equal "published", version.reload.status
    assert_predicate version, :indexed
  end
end
