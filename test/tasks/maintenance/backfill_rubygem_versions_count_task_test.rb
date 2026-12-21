# frozen_string_literal: true

require "test_helper"

class Maintenance::BackfillRubygemVersionsCountTaskTest < ActiveSupport::TestCase
  setup do
    @task = Maintenance::BackfillRubygemVersionsCountTask.new
  end

  test "#collection includes gems with and without versions" do
    with_versions = create(:rubygem)
    create(:version, rubygem: with_versions)
    without_versions = create(:rubygem)

    assert_equal [with_versions.id, without_versions.id], @task.collection.order(:id).ids
  end

  test "#process sets the count of the gem's versions, including yanked ones" do
    rubygem = create(:rubygem)
    create(:version, rubygem: rubygem, number: "1.0.0")
    create(:version, rubygem: rubygem, number: "2.0.0", indexed: false)
    other = create(:rubygem)
    create(:version, rubygem: other)
    Rubygem.update_all(versions_count: 0)

    Maintenance::BackfillRubygemVersionsCountTask.process(@task.collection.find(rubygem.id))

    assert_equal 2, rubygem.reload[:versions_count]
    assert_equal 0, other.reload[:versions_count]
  end

  test "#process counts versions pushed after the gem was loaded" do
    rubygem = create(:rubygem)
    create(:version, rubygem: rubygem, number: "1.0.0")
    rubygem.update_column(:versions_count, 0)
    stale_rubygem = @task.collection.find(rubygem.id)

    create(:version, rubygem: Rubygem.find(rubygem.id), number: "2.0.0")
    Maintenance::BackfillRubygemVersionsCountTask.process(stale_rubygem)

    assert_equal 2, rubygem.reload[:versions_count]

    Maintenance::BackfillRubygemVersionsCountTask.process(stale_rubygem)

    assert_equal 2, rubygem.reload[:versions_count]
  end

  test "#process skips a gem deleted after being loaded" do
    rubygem = create(:rubygem)
    loaded = @task.collection.find(rubygem.id)
    rubygem.destroy!

    Maintenance::BackfillRubygemVersionsCountTask.process(loaded)

    refute Rubygem.exists?(rubygem.id)
  end
end
