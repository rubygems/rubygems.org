# frozen_string_literal: true

require "test_helper"

class CompactIndexVersionsTest < ActiveSupport::TestCase
  setup do
    @ts = 5.minutes.ago
  end

  context ".compact_index_versions" do
    should "include Ruby ABI and content address for created versions" do
      rubygem = create(:rubygem, name: "skinny")
      version = create(
        :version,
        rubygem:,
        number: "2.9.0",
        platform: "x86_64-linux-musl",
        gem_platform: "x86_64-linux-musl",
        required_ruby_version: "~> 3.2.0",
        sha256: Digest::SHA2.base64digest("skinny-2.9.0-x86_64-linux-musl"),
        created_at: 2.days.ago,
        info_checksum_v2: "skinny-info",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.2"
      )

      versions = GemInfo.compact_index_versions(3.days.ago)
      gem = versions.find { |compact_index_gem| compact_index_gem.name == "skinny" }

      assert_equal "3.2", gem.versions.first.ruby_abi
      assert_equal version.content_address, gem.versions.first.content_address
    end

    should "return no content address for unplatformed versions" do
      rubygem = create(:rubygem, name: "datestamped")
      create(
        :version,
        rubygem:,
        number: "20260101",
        platform: "ruby",
        required_ruby_version: "~> 3.2.0",
        created_at: 2.days.ago,
        info_checksum_v2: "datestamped-info"
      )

      versions = GemInfo.compact_index_versions(3.days.ago)
      gem = versions.find { |compact_index_gem| compact_index_gem.name == "datestamped" }

      assert_nil gem.versions.first.content_address
      assert_equal "20260101", gem.versions.first.version_token
    end

    should "return all versions created after given date" do
      create(:version, number: "0.0.1", created_at: 10.days.ago)
      rubygem = create(:rubygem, name: "foo")
      create(:version, rubygem: rubygem, number: "2.0.0", created_at: 2.days.ago, info_checksum_v2: "v2qw2dwe")
      create(:version, rubygem: rubygem, number: "1.0.1", created_at: 3.days.ago, info_checksum_v2: "v232ddwe")

      versions = GemInfo.compact_index_versions(4.days.ago)

      expected_versions = [
        CompactIndex::Gem.new("foo", [CompactIndex::GemVersionV2.new("1.0.1", "ruby", nil, "v232ddwe")]),
        CompactIndex::Gem.new("foo", [CompactIndex::GemVersionV2.new("2.0.0", "ruby", nil, "v2qw2dwe")])
      ]

      assert_equal expected_versions, versions
    end

    should "return yanked versions" do
      rubygem = create(:rubygem, name: "bar")
      create(:version, :yanked, rubygem: rubygem, number: "1.0.0", created_at: 10.days.ago,
                                yanked_at: 1.day.ago, yanked_info_checksum_v2: "v2yanked")

      versions = GemInfo.compact_index_versions(4.days.ago)

      assert_includes versions,
        CompactIndex::Gem.new("bar", [CompactIndex::GemVersionV2.new("-1.0.0", "ruby", nil, "v2yanked")])
    end

    should "return yanked content-addressable versions with a content-addressed token" do
      rubygem = create(:rubygem, name: "skinny-yanked")
      version = create(:version, :yanked, rubygem: rubygem, number: "1.0.0", platform: "x86_64-linux-musl",
        gem_platform: "x86_64-linux-musl", required_ruby_version: "~> 3.2.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.2",
        sha256: Digest::SHA2.base64digest("skinny-yanked-1.0.0"), created_at: 10.days.ago,
        yanked_at: 1.day.ago, yanked_info_checksum_v2: "v2yanked")

      versions = GemInfo.compact_index_versions(4.days.ago)
      gem = versions.find { |candidate| candidate.name == "skinny-yanked" }

      assert_equal "-1.0.0-#{version.content_address}", gem.versions.first.version_token
    end
  end

  context ".compact_index_public_versions" do
    should "include Ruby ABI and content address for public versions" do
      rubygem = create(:rubygem, name: "skinny-public")
      version = create(
        :version,
        rubygem:,
        number: "2.9.0",
        platform: "x86_64-linux-musl",
        gem_platform: "x86_64-linux-musl",
        required_ruby_version: "~> 3.2.0",
        sha256: Digest::SHA2.base64digest("skinny-public-2.9.0-x86_64-linux-musl"),
        created_at: @ts,
        info_checksum_v2: "skinny-public-info",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.2"
      )

      versions = GemInfo.compact_index_public_versions(@ts)
      gem = versions.find { |compact_index_gem| compact_index_gem.name == "skinny-public" }

      assert_equal "3.2", gem.versions.first.ruby_abi
      assert_equal version.content_address, gem.versions.first.content_address
    end

    should "not return version updated after timestamp" do
      version = create(:version, number: "0.0.1", created_at: @ts, info_checksum_v2: "v2qw2dwe")
      _updated_after_ts = create(:version, number: "2.0.0", created_at: @ts + 1.second, info_checksum_v2: "v2qw2dwe")

      versions = GemInfo.compact_index_public_versions(@ts)

      expected_versions = [CompactIndex::Gem.new(
        version.rubygem.name,
        [CompactIndex::GemVersionV2.new(version.number, version.platform, version.sha256, version.info_checksum_v2)]
      )]

      assert_equal expected_versions, versions
    end

    should "not return yanked versions" do
      rubygem = create(:rubygem, name: "bar")
      indexed_version = create(:version, rubygem: rubygem, number: "1.0.0", created_at: 10.minutes.ago, info_checksum_v2: "v2qw2dwe")
      create(:version, :yanked, rubygem: rubygem, number: "2.0.0", created_at: 9.minutes.ago,
                                yanked_at: 8.minutes.ago, yanked_info_checksum_v2: "v2yanked")

      versions = GemInfo.compact_index_public_versions(@ts)

      assert_includes versions, CompactIndex::Gem.new("bar", [CompactIndex::GemVersionV2.new("1.0.0", "ruby", indexed_version.sha256, "v2yanked")])
    end

    should "fall back to info_checksum_v2 for yanked rows missing yanked_info_checksum_v2" do
      rubygem = create(:rubygem, name: "bar")
      indexed_version = create(:version, rubygem: rubygem, number: "1.0.0", created_at: 10.minutes.ago, info_checksum_v2: "v2qw2dwe")
      create(:version, :yanked, rubygem: rubygem, number: "2.0.0", created_at: 9.minutes.ago,
                                yanked_at: 8.minutes.ago, info_checksum_v2: "v2qw2dwe",
                                yanked_info_checksum_v2: nil)

      versions = GemInfo.compact_index_public_versions(@ts)

      assert_includes versions, CompactIndex::Gem.new("bar", [CompactIndex::GemVersionV2.new("1.0.0", "ruby", indexed_version.sha256, "v2qw2dwe")])
    end

    should "stream public versions one gem at a time" do
      rubygem = create(:rubygem, name: "bar")
      indexed_version = create(:version, rubygem: rubygem, number: "1.0.0", created_at: 10.minutes.ago, info_checksum_v2: "v2qw2dwe")
      create(:version, :yanked, rubygem: rubygem, number: "2.0.0", created_at: 9.minutes.ago,
                                yanked_at: 8.minutes.ago, yanked_info_checksum_v2: "v2yanked")

      versions = GemInfo.each_compact_index_public_version(@ts).to_a

      assert_includes versions, CompactIndex::Gem.new("bar", [CompactIndex::GemVersionV2.new("1.0.0", "ruby", indexed_version.sha256, "v2yanked")])
      assert_equal GemInfo.compact_index_public_versions(@ts), versions
    end

    should "order gems by byte order, matching the previous gems.sort! behavior" do
      names = %w[Zzz aaa Mmm nnn]
      names.shuffle.each do |name|
        rubygem = create(:rubygem, name:)
        create(:version, rubygem:, number: "1.0.0", created_at: 10.minutes.ago, info_checksum_v2: "v2qw2dwe")
      end

      streamed_names = GemInfo.each_compact_index_public_version(@ts).map(&:name)
      relevant_names = streamed_names & names

      assert_equal names.sort, relevant_names
    end

    should "read versions one batch of gems at a time" do
      %w[alpha beta gamma].each do |name|
        create(:version, rubygem: create(:rubygem, name:), number: "1.0.0", created_at: 10.minutes.ago)
      end

      names = nil
      assert_queries_match(/FROM rubygems AS r, versions AS v/, count: 2) do
        names = GemInfo.each_compact_index_public_version(@ts, batch_size: 2).map(&:name)
      end

      assert_equal %w[alpha beta gamma], names
    end

    should "return the same gems in the same order regardless of batch size" do
      %w[Zzz aaa Mmm nnn].shuffle.each do |name|
        rubygem = create(:rubygem, name:)
        create(:version, rubygem:, number: "1.0.0", created_at: 20.minutes.ago, info_checksum_v2: "#{name}-1")
        create(:version, rubygem:, number: "2.0.0", created_at: 15.minutes.ago, info_checksum_v2: "#{name}-2")
        next unless %w[Zzz Mmm].include?(name)

        create(:version, :yanked, rubygem:, number: "3.0.0", created_at: 12.minutes.ago,
                                  yanked_at: 10.minutes.ago, yanked_info_checksum_v2: "#{name}-yanked")
      end
      create(:rubygem, name: "no-versions")

      single_batch = GemInfo.each_compact_index_public_version(@ts).to_a

      assert_equal %w[Mmm Zzz aaa nnn], single_batch.map(&:name)
      [1, 2, 3].each do |batch_size|
        assert_equal single_batch, GemInfo.each_compact_index_public_version(@ts, batch_size:).to_a
      end
    end

    should "leave the connection as it was when the caller stops early, raises, or nests" do
      %w[alpha beta].each do |name|
        create(:version, rubygem: create(:rubygem, name:), number: "1.0.0", created_at: 10.minutes.ago)
      end
      connection = ActiveRecord::Base.connection
      open_transactions = connection.open_transactions

      assert_equal "alpha", GemInfo.each_compact_index_public_version(@ts, batch_size: 1).first.name
      assert_raises(RuntimeError) do
        GemInfo.each_compact_index_public_version(@ts, batch_size: 1) { |gem| raise "boom" if gem.name == "alpha" }
      end
      GemInfo.each_compact_index_public_version(@ts, batch_size: 1).next
      nested = GemInfo.each_compact_index_public_version(@ts, batch_size: 1).map do
        GemInfo.each_compact_index_public_version(@ts, batch_size: 1).map(&:name)
      end

      assert_equal [%w[alpha beta], %w[alpha beta]], nested
      assert_equal open_transactions, connection.open_transactions
      assert_equal %w[alpha beta], GemInfo.each_compact_index_public_version(@ts).map(&:name)
    end

    should "neither skip nor duplicate versions when gems change between batches" do
      alpha, beta, gamma = %w[alpha beta gamma].map { |name| create(:rubygem, name:) }
      create(:version, rubygem: alpha, number: "1.0.0", created_at: 10.minutes.ago, info_checksum_v2: "alpha-1")
      create(:version, rubygem: beta, number: "1.0.0", created_at: 10.minutes.ago, info_checksum_v2: "beta-1")
      beta_two = create(:version, rubygem: beta, number: "2.0.0", created_at: 9.minutes.ago, info_checksum_v2: "beta-2")
      create(:version, rubygem: gamma, number: "1.0.0", created_at: 10.minutes.ago, info_checksum_v2: "gamma-1")

      gems = []
      GemInfo.each_compact_index_public_version(@ts, batch_size: 1) do |gem|
        gems << gem
        next unless gems.one?

        create(:version, rubygem: gamma, number: "2.0.0", created_at: Time.current, info_checksum_v2: "gamma-2")
        create(:version, rubygem: create(:rubygem, name: "aaa-new"), number: "1.0.0", created_at: Time.current)
        beta_two.update_columns(indexed: false, yanked_at: Time.current, yanked_info_checksum_v2: "beta-yanked")
      end

      assert_equal %w[alpha beta gamma], gems.map(&:name)
      version_numbers = gems.map { |gem| gem.versions.map(&:number) }
      info_checksums = gems.map { |gem| gem.versions.last.info_checksum }

      assert_equal [%w[1.0.0], %w[1.0.0], %w[1.0.0]], version_numbers
      assert_equal %w[alpha-1 beta-yanked gamma-1], info_checksums
    end
  end
end
