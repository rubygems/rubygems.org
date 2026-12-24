# frozen_string_literal: true

require "test_helper"

class VersionAfterWriteTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @admin = create(:admin_github_user, :is_admin)
  end

  test "does not publish a staged version" do
    version = create(:version, indexed: false, yanked_at: nil, status: "staged", created_at: 2.days.ago)

    assert_no_enqueued_jobs do
      Avo::Actions::VersionAfterWrite.new.handle(
        fields: { comment: "finish the push" },
        current_user: @admin,
        resource: nil,
        records: [version],
        query: nil
      )
    end

    version.reload

    assert_equal "staged", version.status
    refute version.indexed
  end

  test "finishes a pushing version" do
    version = create(:version, indexed: false, yanked_at: nil, status: "pushing", created_at: 1.minute.ago)

    Avo::Actions::VersionAfterWrite.new.handle(
      fields: { comment: "finish the push" },
      current_user: @admin,
      resource: nil,
      records: [version],
      query: nil
    )

    version.reload

    assert version.indexed
    assert_equal "published", version.status
    assert_predicate version.published_at, :present?
  end

  test "keeps the first published_at when the version is already published" do
    published_at = 2.days.ago.change(usec: 0)
    version = create(:version, indexed: true, status: "published", published_at:)

    Avo::Actions::VersionAfterWrite.new.handle(
      fields: { comment: "run the job again" },
      current_user: @admin,
      resource: nil,
      records: [version],
      query: nil
    )

    assert_equal published_at, version.reload.published_at
  end
end
