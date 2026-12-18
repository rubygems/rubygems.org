# frozen_string_literal: true

require "test_helper"

class VersionAfterWriteTest < ActiveSupport::TestCase
  setup do
    @admin = create(:admin_github_user, :is_admin)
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
end
