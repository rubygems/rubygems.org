# frozen_string_literal: true

require "test_helper"

class Maintenance::BackfillVersionPublishedAtTaskTest < ActiveSupport::TestCase
  context "#process" do
    should "copy created_at onto an indexed version that has no published_at" do
      version = create(:version, created_at: 3.days.ago)
      version.update_column(:published_at, nil)

      Maintenance::BackfillVersionPublishedAtTask.process(version)

      assert_equal version.created_at, version.reload.published_at
    end

    should "leave a version that already has published_at" do
      published_at = 2.days.ago.change(usec: 0)
      version = create(:version, created_at: 3.days.ago, published_at: published_at)

      Maintenance::BackfillVersionPublishedAtTask.process(version)

      assert_equal published_at, version.reload.published_at
    end
  end
end
