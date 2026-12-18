# frozen_string_literal: true

require "test_helper"

class Maintenance::BackfillVersionStatusTaskTest < ActiveSupport::TestCase
  context "#collection" do
    should "return versions without a status" do
      classified = create(:version, status: "published")
      pending = create(:version, status: nil)

      assert_equal [pending], Maintenance::BackfillVersionStatusTask.collection.to_a
      refute_includes Maintenance::BackfillVersionStatusTask.collection, classified
    end
  end

  context "#process" do
    should "mark an indexed row published" do
      version = create(:version, indexed: true, status: nil)

      Maintenance::BackfillVersionStatusTask.process(version)

      assert_equal "published", version.reload.status
      assert_predicate version, :indexed?
    end

    should "mark an unindexed row with yanked_at yanked" do
      version = create(:version, :yanked, status: nil)

      Maintenance::BackfillVersionStatusTask.process(version)

      assert_equal "yanked", version.reload.status
    end

    should "mark an old unindexed row without a yank pushing" do
      version = create(:version, indexed: false, yanked_at: nil, created_at: 11.minutes.ago, status: nil)

      Maintenance::BackfillVersionStatusTask.process(version)

      assert_equal "pushing", version.reload.status
    end

    should "leave an already classified row alone" do
      version = create(:version, indexed: false, yanked_at: nil, created_at: 11.minutes.ago, status: "pushing")

      Maintenance::BackfillVersionStatusTask.process(version)

      assert_equal "pushing", version.reload.status
    end

    should "mark a deletion with a null version_id as yanked" do
      version = create(:version, indexed: false, yanked_at: nil, created_at: 11.minutes.ago, status: nil)
      Deletion.insert!({
        user_id: create(:user).id,
        rubygem: version.rubygem.name,
        number: version.number,
        platform: version.platform,
        ruby_abi: nil,
        created_at: Time.current,
        updated_at: Time.current
      })

      Maintenance::BackfillVersionStatusTask.process(version)

      assert_equal "yanked", version.reload.status
    end
  end
end
