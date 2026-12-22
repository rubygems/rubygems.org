# frozen_string_literal: true

require "test_helper"

class GemDownloadTest < ActiveSupport::TestCase
  include SearchKickHelper

  setup do
    create(:gem_download, count: 0)
  end

  context ".increment" do
    should "not update if download doesnt exist" do
      assert_equal 0, GemDownload.increment(1, rubygem_id: 1)
    end

    should "not update if download count is nil" do
      download = create(:gem_download, rubygem_id: 1, version_id: 0, count: nil)
      GemDownload.increment(1, rubygem_id: 1)
      download.reload

      assert_nil download.count
    end

    should "update the count" do
      create(:gem_download, rubygem_id: 1, version_id: 1, count: 0)
      GemDownload.increment(1, rubygem_id: 1, version_id: 1)

      assert_equal 1, GemDownload.where(rubygem_id: 1, version_id: 1).first.count
    end

    should "take optional count warg" do
      version = create(:version)
      rubygem = version.rubygem

      GemDownload.increment(100, rubygem_id: version.rubygem_id, version_id: version.id)
      GemDownload.increment(100, rubygem_id: version.rubygem_id)

      assert_equal 100, GemDownload.count_for_version(version.id)
      assert_equal 100, GemDownload.count_for_rubygem(rubygem.id)
    end
  end

  uses_transaction :test_update_the_count_atomically
  def test_update_the_count_atomically
    create(:gem_download, rubygem_id: 1, version_id: 1, count: 0)

    25.times do
      Array.new(4) do
        Thread.new { GemDownload.increment(1, rubygem_id: 1, version_id: 1) }
      end.each(&:join)
    end

    assert_equal 100, GemDownload.where(rubygem_id: 1, version_id: 1).first.count
  ensure
    GemDownload.delete_all
  end

  context ".bulk_update" do
    context "with multiple versions of same gem" do
      setup do
        @versions = create_list(:version, 2)
        @gems     = @versions.map(&:rubygem)
        @versions << create(:version, rubygem: @gems[0])
        @counts   = Array.new(3) { rand(100) }
        @data     = @versions.map.with_index { |v, i| [v.full_name, @counts[i]] }
        @gem_downloads = [(@counts[0] + @counts[2]), @counts[1]]
        @gems.each { |gem| gem.reindex(refresh: true) }
      end

      should "write the proper values" do
        GemDownload.bulk_update(@data)

        3.times do |i|
          assert_equal @counts[i], GemDownload.count_for_version(@versions[i].id)
        end

        2.times do |i|
          assert_equal @gem_downloads[i], GemDownload.count_for_rubygem(@gems[i].id)
          assert_equal @gem_downloads[i], es_downloads(@gems[i].id)
        end
      end

      should "update total_count when elasticsearch is down" do
        elasticsearch_down do
          GemDownload.bulk_update(@data)
          total_count = @counts.sum

          assert_equal total_count, GemDownload.total_count
        end
      end
    end

    should "bypass and clear query cache during apply_bulk_update" do
      rubygem = create(:rubygem)
      updates = { updates_by_version: [], updates_by_gem: { rubygem.id => 1 }, total_count: 0 }

      cached_count = GemDownload.connection.cache do
        assert_equal 0, GemDownload.count_for_rubygem(rubygem.id)
        assert_equal({ rubygem.id => 1 }, GemDownload.apply_bulk_update(updates))
        assert_equal({ rubygem.id => 2 }, GemDownload.apply_bulk_update(updates))
        GemDownload.count_for_rubygem(rubygem.id)
      end

      assert_equal 2, cached_count
      assert_equal 2, GemDownload.count_for_rubygem(rubygem.id)
    end

    context "with initial downloads" do
      setup do
        @gem_downloads = Array.new(3) { rand(100) }
        @gems = Array.new(3) { |i| create(:rubygem, downloads: @gem_downloads[i]) }
        counts = Array.new(3) { rand(100) }
        data = []

        [2, 0, 1].each do |i|
          create(:version, rubygem: @gems[i]).tap do |version|
            data << [version.full_name, counts[i]]
            @gem_downloads[i] += counts[i]
          end
        end
        @gems.each { |gem| gem.reindex(refresh: true) }
        GemDownload.bulk_update(data)
        @gems.each(&:reload)
      end

      should "update rubygems downloads irrespective of rubygem_ids order" do
        2.times.each do |i|
          assert_equal @gem_downloads[i], es_downloads(@gems[i].id)
          assert_equal @gem_downloads[i], GemDownload.count_for_rubygem(@gems[i].id)
        end
      end

      should "set version_downloads of ES record with most_recent version downloads" do
        2.times.each do |i|
          most_recent_version = @gems[i].most_recent_version

          assert_equal most_recent_version.downloads_count, es_version_downloads(@gems[i].id)
        end
      end
    end

    context "with prerelease versions" do
      setup do
        @rubygem = create(:rubygem, number: "0.0.1.rc")
        @rubygem2 = create(:rubygem, number: "0.0.2.rc")
        @rubygem.reindex(refresh: true)
        @rubygem2.reindex(refresh: true)
        @version1 = @rubygem.most_recent_version
        @version2 = @rubygem2.most_recent_version
      end

      should "set version_downloads of ES record with prerelease downloads without N+1 rubygem queries" do
        rubygem_queries = []
        callback = lambda do |_name, _start, _finish, _id, payload|
          rubygem_queries << payload[:sql] if payload[:sql].include?('FROM "rubygems"')
        end

        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
          GemDownload.bulk_update([[@version1.full_name, 40], [@version2.full_name, 15]])
        end

        assert_empty rubygem_queries
        assert_equal 40, es_version_downloads(@rubygem.id)
        assert_equal 15, es_version_downloads(@rubygem2.id)
      end
    end

    context "with a platform version newer than its ruby version" do
      setup do
        @rubygem = create(:rubygem)
        ruby = create(:version, rubygem: @rubygem, number: "1.0.0")
        @java = create(:version, rubygem: @rubygem, number: "2.0.0", platform: "java")
        @rubygem.reindex(refresh: true)
        GemDownload.bulk_update([[ruby.full_name, 7], [@java.full_name, 40]])
      end

      should "set version_downloads of ES record with the newest version's downloads" do
        assert_equal 40, es_version_downloads(@rubygem.id)
      end
    end

    context "with no ruby platform versions" do
      setup do
        @version = create(:version, platform: "java")
        @version.rubygem.reindex(refresh: true)
        version_downloads = [@version.full_name, 40]
        GemDownload.bulk_update([version_downloads])
      end

      should "set version_downloads of ES record with platform downloads" do
        assert_equal 40, es_version_downloads(@version.rubygem.id)
      end
    end
  end

  context ".most_downloaded_gem_count" do
    setup do
      versions = create_list(:version, 20) # rubocop:disable FactoryBot/ExcessiveCreateList
      @counts  = Array.new(20) { rand(100) }
      data     = versions.map.with_index { |v, i| [v.full_name, @counts[i]] }

      GemDownload.bulk_update(data)
    end

    should "return count of most downloaded gem" do
      assert_equal @counts.max, GemDownload.most_downloaded_gem_count
    end
  end

  should "not count, wrong named versions" do
    GemDownload.bulk_update([["foonotexists", 100]])

    assert_equal 0, GemDownload.total_count

    version = create(:version)
    GemDownload.bulk_update([["foonotexists", 100], ["dddd", 50], [version.full_name, 2]])

    assert_equal 2, GemDownload.total_count
  end

  should "write global downloads count" do
    counts = Array.new(3) { [create(:version).full_name, 2] }
    GemDownload.bulk_update(counts)

    assert_equal 6, GemDownload.total_count
  end

  should "track platform gem downloads correctly" do
    rubygem = create(:rubygem)
    version = create(:version, rubygem: rubygem, platform: "mswin32-60")
    other_platform_version = create(:version, rubygem: rubygem, platform: "mswin32")

    GemDownload.bulk_update([[version.full_name, 1]])

    assert_equal 1, GemDownload.count_for_version(version.id)
    assert_equal 1, GemDownload.count_for_rubygem(rubygem.id)
    assert_equal 0, GemDownload.count_for_version(other_platform_version.id)

    assert_equal 1, GemDownload.total_count
  end

  should "track version count" do
    version = create(:version)
    counts = Array.new(3) { |n| [version.full_name, n + 1] }
    GemDownload.bulk_update(counts)

    assert_equal 6, GemDownload.count_for_version(version.id)
  end

  should "find most downloaded all time" do
    @rubygem1 = create(:rubygem)
    @version1 = create(:version, rubygem: @rubygem1)
    @version2 = create(:version, rubygem: @rubygem1)

    @rubygem2 = create(:rubygem)
    @version3 = create(:version, rubygem: @rubygem2)

    @rubygem3 = create(:rubygem)
    @version4 = create(:version, rubygem: @rubygem3)

    GemDownload.increment(1, rubygem_id: @rubygem1, version_id: @version1.id)
    GemDownload.increment(1, rubygem_id: @rubygem1, version_id: @version2.id)
    GemDownload.increment(1, rubygem_id: @rubygem2, version_id: @version3.id)
    GemDownload.increment(1, rubygem_id: @rubygem3, version_id: @version1.id)
    3.times { GemDownload.increment(1, rubygem_id: @rubygem2, version_id: @version3.id) }
    2.times { GemDownload.increment(1, rubygem_id: @rubygem1, version_id: @version2.id) }

    gem_download_order = [@version3, @version2, @version1, @version4].map(&:gem_download)

    assert_equal gem_download_order, GemDownload.most_downloaded_gems
  end

  should "find download count by gems id" do
    rubygem = create(:rubygem)
    version1 = create(:version, rubygem: rubygem)
    version2 = create(:version, rubygem: rubygem)
    GemDownload.bulk_update([[version1.full_name, 3], [version2.full_name, 2]])

    assert_equal 5, GemDownload.count_for_rubygem(rubygem.id)
    assert_equal 3, GemDownload.count_for_version(version1.id)
    assert_equal 2, GemDownload.count_for_version(version2.id)
  end

  should "not allow the same gemdownload twice" do
    create(:gem_download, rubygem_id: 1, version_id: 0)
    assert_raises(ActiveRecord::RecordNotUnique) do
      GemDownload.create!(rubygem_id: 1, version_id: 0)
    end
  end
end
