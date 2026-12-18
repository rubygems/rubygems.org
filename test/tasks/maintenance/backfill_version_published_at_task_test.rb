# frozen_string_literal: true

require "test_helper"

class Maintenance::BackfillVersionPublishedAtTaskTest < ActiveSupport::TestCase
  context "#collection" do
    should "return indexed versions without published_at" do
      pending = create(:version)
      pending.update_column(:published_at, nil)
      create(:version)
      unindexed = create(:version, indexed: false)

      assert_equal [pending], Maintenance::BackfillVersionPublishedAtTask.collection.to_a
      refute_includes Maintenance::BackfillVersionPublishedAtTask.collection, unindexed
    end
  end

  context "#process" do
    should "copy created_at onto an indexed version that has no published_at" do
      version = create(:version, created_at: 3.days.ago)
      version.update_column(:published_at, nil)

      Maintenance::BackfillVersionPublishedAtTask.process(version)

      version.reload

      assert_equal version.created_at, version.published_at
    end

    should "leave a version that already has published_at" do
      published_at = 2.days.ago.change(usec: 0)
      version = create(:version, created_at: 3.days.ago, published_at: published_at)

      Maintenance::BackfillVersionPublishedAtTask.process(version)

      assert_equal published_at, version.reload.published_at
    end

    should "leave published_at nil when the version is not indexed" do
      version = create(:version, indexed: false)

      Maintenance::BackfillVersionPublishedAtTask.process(version)

      assert_nil version.reload.published_at
    end

    should "leave published_at nil when the version is yanked after it was loaded" do
      version = create(:version, created_at: 3.days.ago)
      version.update_column(:published_at, nil)
      stale = Maintenance::BackfillVersionPublishedAtTask.collection.find(version.id)
      version.update_columns(indexed: false, yanked_at: Time.current)

      Maintenance::BackfillVersionPublishedAtTask.process(stale)

      assert_nil version.reload.published_at
    end

    should "keep a published_at committed after the row was loaded" do
      version = create(:version, created_at: 3.days.ago)
      version.update_column(:published_at, nil)
      stale = Maintenance::BackfillVersionPublishedAtTask.collection.find(version.id)
      published_at = 1.hour.ago.change(usec: 0)
      version.update_column(:published_at, published_at)

      Maintenance::BackfillVersionPublishedAtTask.process(stale)

      assert_equal published_at, version.reload.published_at
    end
  end
end
