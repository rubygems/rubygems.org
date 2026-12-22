# frozen_string_literal: true

require "test_helper"

class RubygemTest < ActiveSupport::TestCase
  context "versions counter cache" do
    setup do
      @rubygem = create(:rubygem)
      @other = create(:rubygem)
      create(:version, rubygem: @other)
    end

    should "track version creates and destroys on the owning gem only" do
      first = create(:version, rubygem: @rubygem, number: "1.0.0")
      create(:version, rubygem: @rubygem, number: "2.0.0")

      assert_equal 2, @rubygem.reload.versions_count

      Version.find(first.id).destroy!

      assert_equal 1, @rubygem.reload.versions_count
      assert_equal 1, @other.reload.versions_count
    end

    should "count pushes through separately loaded copies of the gem" do
      create(:version, rubygem: @rubygem, number: "1.0.0")
      first_copy = Rubygem.find(@rubygem.id)
      second_copy = Rubygem.find(@rubygem.id)
      second_copy.versions.load

      create(:version, rubygem: first_copy, number: "2.0.0")
      create(:version, rubygem: second_copy, number: "3.0.0")

      assert_equal 3, @rubygem.reload.versions_count
    end

    should "read the version count without querying versions" do
      create(:version, rubygem: @rubygem, number: "1.0.0")
      create(:version, rubygem: @rubygem, number: "2.0.0")
      rubygem = Rubygem.find(@rubygem.id)

      assert_no_queries_match(/FROM "versions"/) do
        assert_equal 2, rubygem.versions.size
      end
    end
  end

  context "with a prefix reserved by an organization" do
    setup do
      @organization = create(:organization, handle: "acme-corp")
      @admin = create(:user)
      create(:membership, :admin, user: @admin, organization: @organization)
    end

    should "reject a new gem name covered by the prefix" do
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      rubygem = build(:rubygem, name: "acme-widgets")

      refute_predicate rubygem, :valid?
      assert_includes rubygem.errors[:name],
                      "'acme-widgets' starts with 'acme', a prefix reserved by the acme-corp organization. " \
                      "If you are an admin of acme-corp, add `spec.metadata[\"rubygems_organization\"] = \"acme-corp\"` " \
                      "to your gemspec to push it to the organization."
    end

    should "reject a new gem name covered by the prefix of a deleted organization" do
      create(:prefix_reservation, organization: @organization, prefix: "acme")
      @organization.update!(deleted_at: Time.zone.now)

      rubygem = build(:rubygem, name: "acme-widgets")
      rubygem.claim_for_organization(@organization, by: @admin)

      refute_predicate rubygem, :valid?
      assert_includes rubygem.errors[:name], "'acme-widgets' starts with 'acme', a reserved prefix."
    end

    should "reject a name that runs the prefix together with the rest of the name" do
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      refute_predicate build(:rubygem, name: "acmewidgets"), :valid?
    end

    should "reject a name with an underscore after the prefix" do
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      refute_predicate build(:rubygem, name: "acme_widgets"), :valid?
    end

    should "reject a name covered by the prefix regardless of case" do
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      rubygem = build(:rubygem, name: "Acme-Widgets")

      refute_predicate rubygem, :valid?
      assert_includes rubygem.errors[:name],
                      "'Acme-Widgets' starts with 'acme', a prefix reserved by the acme-corp organization. " \
                      "If you are an admin of acme-corp, add `spec.metadata[\"rubygems_organization\"] = \"acme-corp\"` " \
                      "to your gemspec to push it to the organization."
      refute_predicate build(:rubygem, name: "ACMEwidgets"), :valid?
    end

    should "allow a name that only looks like the prefix" do
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      assert_predicate build(:rubygem, name: "acm-widgets"), :valid?
    end

    should "not treat an underscore in the prefix as a wildcard" do
      create(:prefix_reservation, organization: @organization, prefix: "acme_co")

      assert_predicate build(:rubygem, name: "acme-corp-widgets"), :valid?
    end

    should "let a gem that predates the reservation keep pushing versions" do
      rubygem = create(:rubygem, name: "acme-widgets", owners: [create(:user)])
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      assert_predicate rubygem, :valid?
      assert_predicate create(:version, rubygem: rubygem, number: "1.0.0"), :persisted?
    end

    should "reject renaming a gem into the prefix" do
      rubygem = create(:rubygem, name: "widgets")
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      rubygem.name = "acme-widgets"

      refute_predicate rubygem, :valid?
    end

    should "allow a new gem an admin claims for the organization" do
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      rubygem = build(:rubygem, name: "acme-widgets")
      rubygem.claim_for_organization(@organization, by: @admin)

      assert_predicate rubygem, :valid?
    end

    should "reject a new gem an admin pushes without claiming the organization" do
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      rubygem = build(:rubygem, name: "acme-widgets")
      rubygem.pushed_by = @admin

      refute_predicate rubygem, :valid?
    end

    should "allow renaming a gem that belongs to the organization into the prefix" do
      rubygem = create(:rubygem, name: "widgets", organization: @organization)
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      rubygem.name = "acme-widgets"

      assert_predicate rubygem, :valid?
    end

    should "reject a rename by an admin when the gem is not in the organization" do
      rubygem = create(:rubygem, name: "widgets", owners: [@admin])
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      rubygem.name = "acme-widgets"

      refute_predicate rubygem, :valid?
    end

    should "reject a gem pushed by someone outside the organization" do
      create(:prefix_reservation, organization: @organization, prefix: "acme")

      rubygem = build(:rubygem, name: "acme-widgets")
      rubygem.pushed_by = create(:user)

      refute_predicate rubygem, :valid?
    end
  end

  context "with a saved rubygem" do
    setup do
      @rubygem = Rubygem.new(name: "SomeGem")
    end
    subject { @rubygem }

    should have_many(:audits)
    should have_many(:owners).through(:ownerships)
    should have_many(:ownerships).dependent(:destroy)
    should have_many(:subscribers).through(:subscriptions)
    should have_many(:subscriptions).dependent(:destroy)
    should have_many(:versions).dependent(:destroy)
    should have_many(:web_hooks).dependent(:destroy)
    should have_one(:linkset).dependent(:destroy)
    should belong_to(:organization).optional
    should validate_uniqueness_of(:name).case_insensitive
    should allow_value("rails").for(:name)
    should allow_value("awesome42").for(:name)
    should allow_value("factory_girl").for(:name)
    should allow_value("rack-test").for(:name)
    should allow_value("perftools.rb").for(:name)
    should allow_value("s3-4-2").for(:name)
    should allow_value("its.a.gem.ok").for(:name)
    should_not allow_value("\342\230\203").for(:name)
    should_not allow_value("2.2").for(:name)
    should_not allow_value(".omghi").for(:name)
    should_not allow_value("-omghi").for(:name)
    should_not allow_value("_omghi").for(:name)
    should_not allow_value("omg-").for(:name)
    should_not allow_value("omg.gem").for(:name)

    context "with reserved Ruby gem" do
      setup do
        create(:gem_name_reservation, name: "ruby")
      end
      should_not allow_value("Ruby").for(:name)
    end

    context "that has an invalid name already persisted" do
      setup do
        subject.save!
        subject.update_column(:name, "_")
      end

      should "consider the gem valid" do
        assert_predicate subject, :valid?
      end
    end

    should "be invalid with name longer than maximum field length" do
      @rubygem.name = "r" * (Gemcutter::MAX_FIELD_LENGTH + 1)

      refute_predicate @rubygem, :valid?
      assert_equal(["is too long (maximum is 255 characters)"], @rubygem.errors.messages[:name])
    end

    should "reorder versions with platforms properly" do
      version3_ruby  = create(:version, rubygem: @rubygem, number: "3.0.0", platform: "ruby")
      version3_mswin = create(:version, rubygem: @rubygem, number: "3.0.0", platform: "mswin")
      version2_ruby  = create(:version, rubygem: @rubygem, number: "2.0.0", platform: "ruby")
      version1_linux = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "linux")

      @rubygem.reorder_versions

      assert_equal 0, version3_ruby.reload.position
      assert_equal 0, version3_mswin.reload.position
      assert_equal 1, version2_ruby.reload.position
      assert_equal 2, version1_linux.reload.position

      latest_versions = Version.latest

      assert_includes latest_versions, version3_ruby
      assert_includes latest_versions, version3_mswin

      assert_equal version3_ruby, @rubygem.most_recent_version
    end

    should "skip unchanged non-latest rows while repairing null ordering values" do
      oldest = create(:version, rubygem: @rubygem, number: "1.0.0")
      newest = create(:version, rubygem: @rubygem, number: "3.0.0")
      yanked = create(:version, rubygem: @rubygem, number: "2.0.0", indexed: false)
      yanked.update_columns(position: nil, latest: nil)
      original_tuple = Version.connection.select_value("SELECT ctid::text FROM versions WHERE id = #{oldest.id}")

      @rubygem.reorder_versions

      # ctid changes on every UPDATE, even if the column values stay the same.
      assert_equal original_tuple, Version.connection.select_value("SELECT ctid::text FROM versions WHERE id = #{oldest.id}")
      assert_equal 2, oldest.reload.position
      refute_predicate oldest, :latest?
      assert_equal 1, yanked.reload.position
      refute_nil yanked.latest
      refute_predicate yanked, :latest?
      assert_equal 0, newest.reload.position
      assert_predicate newest, :latest?
    end

    should "find versions by number, platform and Ruby ABI" do
      plain = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "x86_64-linux-musl", gem_platform: "x86_64-linux-musl",
                     required_ruby_version: ">= 3.2")
      abi34 = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "x86_64-linux-musl", gem_platform: "x86_64-linux-musl",
                     required_ruby_version: "~> 3.4.0",
                     required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.4",
                     sha256: Digest::SHA2.base64digest("abi34-1.0.0"))

      assert_equal plain, @rubygem.find_version!(number: "1.0.0", platform: "x86_64-linux-musl")
      assert_equal abi34, @rubygem.find_version!(number: "1.0.0", platform: "x86_64-linux-musl", ruby_abi: "3.4")
      assert_raises(ActiveRecord::RecordNotFound) do
        @rubygem.find_version!(number: "1.0.0", platform: "x86_64-linux-musl", ruby_abi: "3.2")
      end
    end

    should "mark the latest version for each Ruby ABI per platform" do
      abi32_old = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "x86_64-linux-musl", gem_platform: "x86_64-linux-musl",
                         required_ruby_version: "~> 3.2.0",
                         required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.2",
                         sha256: Digest::SHA2.base64digest("abi32-1.0.0"))
      abi32_new = create(:version, rubygem: @rubygem, number: "2.0.0", platform: "x86_64-linux-musl", gem_platform: "x86_64-linux-musl",
                         required_ruby_version: "~> 3.2.0",
                         required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.2",
                         sha256: Digest::SHA2.base64digest("abi32-2.0.0"))
      abi33_new = create(:version, rubygem: @rubygem, number: "2.0.0", platform: "x86_64-linux-musl", gem_platform: "x86_64-linux-musl",
                         required_ruby_version: "~> 3.3.0",
                         required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.3",
                         sha256: Digest::SHA2.base64digest("abi33-2.0.0"))
      plain_ruby = create(:version, rubygem: @rubygem, number: "2.0.0", platform: "ruby")

      @rubygem.reorder_versions

      latest_versions = Version.latest

      assert_includes latest_versions, abi32_new
      assert_includes latest_versions, abi33_new
      assert_includes latest_versions, plain_ruby
      refute_includes latest_versions, abi32_old
    end

    should "order latest platform gems with latest uniquely" do
      pre  = create(:version,
        rubygem: @rubygem,
        number: "1.5.0.pre",
        platform: "ruby",
        prerelease: true)
      ming = create(:version,
        rubygem: @rubygem,
        number: "1.4.2.1",
        platform: "x86-mingw32")
      win = create(:version,
        rubygem: @rubygem,
        number: "1.4.2.1",
        platform: "x86-mswin32")
      ruby = create(:version,
        rubygem: @rubygem,
        number: "1.4.2",
        platform: "ruby")
      java = create(:version,
        rubygem: @rubygem,
        number: "1.4.2",
        platform: "java")
      old = create(:version,
        rubygem: @rubygem,
        number: "1.4.1",
        platform: "ruby")

      @rubygem.reorder_versions

      refute pre.reload.latest
      refute old.reload.latest
      assert ming.reload.latest
      assert win.reload.latest
      assert ruby.reload.latest
      assert java.reload.latest
    end

    should "return the newest platform version for most_recent even if the ruby version is older" do
      version3_java = create(:version, rubygem: @rubygem, number: "3.0.0", platform: "java")
      version2_ruby = create(:version, rubygem: @rubygem, number: "2.0.0", platform: "ruby")

      @rubygem.reorder_versions

      assert_equal version3_java.reload, @rubygem.most_recent_version
      assert_equal version3_java, Rubygem.preload(:most_recent_version).find(@rubygem.id).most_recent_version
      assert version2_ruby.reload.latest
    end

    should "rank equal versions spelled differently together, so the ruby release wins the tie" do
      java = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "java")
      ruby = create(:version, rubygem: @rubygem, number: "1.0", platform: "ruby")

      @rubygem.reorder_versions

      assert_equal ruby.reload.position, java.reload.position
      assert_equal ruby, @rubygem.reload.most_recent_version
    end

    should "preserve the latest indexed artifact for equivalent historical releases on the same platform" do
      original = create(:version, rubygem: @rubygem, number: "1.0.0.0")
      duplicate = create(:version, rubygem: @rubygem, number: "0.9")
      duplicate.update_columns(number: "1.0.0", canonical_number: "1.dedup",
        full_name: "#{@rubygem.name}-1.0.0", gem_full_name: "#{@rubygem.name}-1.0.0")

      [original, duplicate].each do |preferred|
        @rubygem.versions.update_all(latest: false)
        preferred.update_columns(latest: true)
        original.update_columns(position: 1)
        duplicate.update_columns(position: 0)

        2.times do
          @rubygem.reorder_versions

          assert_equal [[@rubygem.name, preferred.number, "ruby"]], @rubygem.versions.rows_for_latest_index
          assert_equal [preferred.id], @rubygem.versions.latest.pluck(:id)
        end
      end

      newer = create(:version, rubygem: @rubygem, number: "2.0")

      assert_equal [newer.id], @rubygem.versions.latest.pluck(:id)
    end

    should "prefer ruby for equivalent versions with legacy positions without reordering" do
      ruby = create(:version, rubygem: @rubygem, number: "1.0", platform: "ruby")
      java = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "java")
      ruby.update_columns(position: 1)
      java.update_columns(position: 0)
      other = create(:rubygem, number: "1.0")
      other_java = create(:version, rubygem: other, number: "2.0", platform: "java")

      assert_equal ruby, @rubygem.reload.most_recent_version
      preloaded = Rubygem.where(id: [@rubygem.id, other.id]).preload(:most_recent_version).index_by(&:id)

      assert_equal ruby, preloaded.fetch(@rubygem.id).most_recent_version
      assert_equal other_java, preloaded.fetch(other.id).most_recent_version
      assert_equal [ruby.id, other_java.id], Version.latest.where(rubygem_id: [@rubygem.id, other.id]).order(:rubygem_id).most_recent_first
        .pluck(Arel.sql("DISTINCT ON (versions.rubygem_id) versions.id"))
      assert_equal [1, 0], [ruby.reload.position, java.reload.position]
    end

    should "keep distinct versions ordered when canonical numbers are missing" do
      ruby = create(:version, rubygem: @rubygem, number: "1.0")
      java = create(:version, rubygem: @rubygem, number: "2.0", platform: "java")
      @rubygem.versions.update_all(canonical_number: nil)

      assert_equal java, @rubygem.reload.most_recent_version
      assert_equal java, Rubygem.preload(:most_recent_version).find(@rubygem.id).most_recent_version
      assert_equal [java.id], Version.latest.where(rubygem_id: @rubygem.id).most_recent_first.limit(1).pluck(:id)
      assert_equal [1, 0], [ruby.reload.position, java.reload.position]
    end

    should "prefer ruby for legacy equivalent releases with missing or uniquified canonical numbers" do
      ruby = create(:version, rubygem: @rubygem, number: "1.0")
      java = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "java")
      java.update_columns(position: 0)

      [nil, "1.dedup"].each do |canonical_number|
        ruby.update_columns(canonical_number: canonical_number, position: 1)

        assert_equal ruby, @rubygem.reload.most_recent_version
        assert_equal ruby, Rubygem.preload(:most_recent_version).find(@rubygem.id).most_recent_version
        assert_equal [ruby.id], Version.latest.where(rubygem_id: @rubygem.id).most_recent_first.limit(1).pluck(:id)
      end
    end

    should "keep literal dedup prerelease suffixes distinct" do
      create(:version, rubygem: @rubygem, number: "1.pre.dedup")
      newer = create(:version, rubygem: @rubygem, number: "1.pre", platform: "java")
      @rubygem.versions.update_all(canonical_number: nil)

      assert_equal newer, @rubygem.reload.most_recent_version
    end

    should "publish and yank releases with zero-prefixed prereleases in their history" do
      create(:version, :yanked, rubygem: @rubygem, number: "0.0.0.pre")
      prerelease = create(:version, rubygem: @rubygem, number: "0.rc1")
      stable = create(:version, rubygem: @rubygem, number: "1.0")

      assert_equal stable, @rubygem.reload.most_recent_version
      assert_equal %w[1.0 0.rc1 0.0.0.pre], @rubygem.versions.by_position.pluck(:number)

      create(:deletion, version: stable, user: create(:user))

      refute_predicate stable.reload, :indexed?
      assert_equal [prerelease], @rubygem.versions.indexed.to_a
    end

    should "not have a most recent version if no versions exist" do
      assert_nil @rubygem.most_recent_version
    end

    should "return the ruby version for most_recent if one exists" do
      create(:version,
        rubygem: @rubygem,
        number: "3.0.0",
        platform: "mswin",
        built_at: 1.year.from_now)
      version3_ruby = create(:version, rubygem: @rubygem, number: "3.0.0", platform: "ruby")

      @rubygem.reorder_versions

      assert_equal version3_ruby, @rubygem.most_recent_version
    end

    should "have a most_recent version if only a platform version exists" do
      version1 = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "linux")

      assert_equal version1, @rubygem.reload.most_recent_version
    end

    should "return the release version for most_recent if one exists" do
      create(:version, rubygem: @rubygem, number: "2.0.pre", platform: "ruby")
      version1 = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "ruby")

      assert_equal version1, @rubygem.reload.most_recent_version
    end

    should "have a most_recent version if only a prerelease version exists" do
      version1pre = create(:version, rubygem: @rubygem, number: "1.0.pre", platform: "ruby")

      assert_equal version1pre, @rubygem.reload.most_recent_version
    end

    should "keep the newer platform prerelease as most_recent after the ruby prerelease is yanked" do
      ruby = create(:version, rubygem: @rubygem, number: "1.0.pre")
      java = create(:version, rubygem: @rubygem, number: "1.0.pre", platform: "java")

      create(:deletion, version: ruby)

      assert_equal java, @rubygem.reload.most_recent_version
      assert_equal java, Rubygem.preload(:most_recent_version).find(@rubygem.id).most_recent_version
    end

    should "return the most recent non-ruby platform version when multiple non-ruby platform versions exist" do
      create(:version, rubygem: @rubygem, number: "0.3.8", platform: "universal-darwin")
      version2 = create(:version, rubygem: @rubygem, number: "0.3.9", platform: "universal-darwin")

      @rubygem.reorder_versions

      assert_equal version2, @rubygem.reload.most_recent_version
    end

    should "return the highest semver version across platforms" do
      create(:version, rubygem: @rubygem, number: "0.3.9", platform: "x86_64-linux")
      version2 = create(:version, rubygem: @rubygem, number: "0.3.10", platform: "universal-darwin")

      @rubygem.reorder_versions

      assert_equal version2, @rubygem.reload.most_recent_version
    end

    should "return the most_recent indexed version when a more recent yanked version exists" do
      create(:version, rubygem: @rubygem, number: "0.1.1", indexed: false)
      indexed_v1 = create(:version, rubygem: @rubygem, number: "0.1.0", indexed: true)

      assert_equal indexed_v1.reload, @rubygem.reload.most_recent_version
    end

    should "return the indexed prerelease when a more recent release is yanked" do
      prerelease = create(:version, rubygem: @rubygem, number: "2.0.0.pre")
      release = create(:version, rubygem: @rubygem, number: "3.0.0")
      create(:deletion, version: release)

      assert_equal prerelease, @rubygem.reload.most_recent_version
      assert_equal prerelease, Rubygem.preload(:most_recent_version).find(@rubygem.id).most_recent_version
    end

    should "load only each gem's most recent version when preloading" do
      newest = %w[1.0.0 1.1.0 2.0.0].map { |number| create(:version, rubygem: @rubygem, number:) }.last
      other = create(:rubygem)
      other_newest = %w[0.1.0 0.2.0 0.3.0].map { |number| create(:version, rubygem: other, number:) }.last
      loaded = 0
      count_versions = ->(*, payload) { loaded += payload[:record_count] if payload[:class_name] == "Version" }

      preloaded = ActiveSupport::Notifications.subscribed(count_versions, "instantiation.active_record") do
        Rubygem.where(id: [@rubygem.id, other.id]).preload(:most_recent_version).index_by(&:id)
      end

      assert_equal 2, loaded
      assert_equal newest, preloaded.fetch(@rubygem.id).most_recent_version
      assert_equal other_newest, preloaded.fetch(other.id).most_recent_version
    end

    should "preload most recent versions across latest, prerelease-only, all-yanked, and empty gems" do
      newest_release = %w[1.0.0 2.0.0].map { |number| create(:version, rubygem: @rubygem, number:) }.last

      prerelease_gem = create(:rubygem)
      create(:version, rubygem: prerelease_gem, number: "1.0.0.pre")
      create(:version, rubygem: prerelease_gem, number: "2.0.0.pre", platform: "ruby")
      newest_prerelease = create(:version, rubygem: prerelease_gem, number: "2.0.0.pre", platform: "java")

      yanked_gem = create(:rubygem)
      create(:version, :yanked, rubygem: yanked_gem, number: "1.0.0")
      create(:version, :yanked, rubygem: yanked_gem, number: "2.0.0", platform: "ruby")
      newest_yanked = create(:version, :yanked, rubygem: yanked_gem, number: "2.0.0", platform: "java")

      empty_gem = create(:rubygem)

      loaded = 0
      count_versions = ->(*, payload) { loaded += payload[:record_count] if payload[:class_name] == "Version" }

      preloaded = ActiveSupport::Notifications.subscribed(count_versions, "instantiation.active_record") do
        Rubygem.where(id: [@rubygem.id, prerelease_gem.id, yanked_gem.id, empty_gem.id])
          .preload(:most_recent_version)
          .strict_loading
          .index_by(&:id)
      end

      assert_equal 3, loaded
      assert_equal newest_release, preloaded.fetch(@rubygem.id).most_recent_version
      assert_equal newest_prerelease, preloaded.fetch(prerelease_gem.id).most_recent_version
      assert_equal newest_yanked, preloaded.fetch(yanked_gem.id).most_recent_version
      assert_nil preloaded.fetch(empty_gem.id).most_recent_version

      direct = Version.most_recent_per_rubygem.where(rubygem_id: @rubygem.id).first

      assert_instance_of Version, direct
      assert_equal newest_release, direct
    end

    should "rank only latest versions when loading most_recent_version for a gem with releases" do
      newest = (1..10).map { |minor| create(:version, rubygem: @rubygem, number: "1.#{minor}.0") }.last

      queries = []
      capture_sql = ->(*, payload) { queries << payload[:sql] if payload[:name] == "Version Load" }
      result = ActiveSupport::Notifications.subscribed(capture_sql, "sql.active_record") do
        @rubygem.reload.most_recent_version
      end

      assert_equal newest, result
      assert_equal 1, queries.size

      plan = JSON.parse(ActiveRecord::Base.connection.select_value("EXPLAIN (ANALYZE, FORMAT JSON) #{queries.first}"))
      window_rows = []
      walk = lambda do |node|
        window_rows << node["Actual Rows"].to_i if node["Node Type"] == "WindowAgg" && node["Actual Loops"].to_i.positive?
        Array(node["Plans"]).each(&walk)
      end
      walk.call(plan.first["Plan"])

      assert_equal [1], window_rows
    end

    should "return latest version on the basis of version number" do
      version = create(:version, rubygem: @rubygem, number: "0.1.1", platform: "ruby", latest: true)
      create(:version, rubygem: @rubygem, number: "0.1.2.rc1", platform: "ruby")
      create(:version, rubygem: @rubygem, number: "0.1.0", platform: "jruby", latest: true)

      assert_equal version, @rubygem.latest_version
    end

    context "#public_versions_with_extra_version" do
      setup do
        @first_version = create(:version,
          rubygem: @rubygem,
          number: "1.0.0",
          position: 1)
        @extra_version = create(:version,
          rubygem: @rubygem,
          number: "0.1.0",
          position: 2)
      end

      should "include public versions" do
        assert_includes @rubygem.public_versions_with_extra_version(@extra_version), @first_version
      end
      should "include extra version" do
        assert_includes @rubygem.public_versions_with_extra_version(@extra_version), @extra_version
      end
      should "maintain proper ordering" do
        versions = @rubygem.public_versions_with_extra_version(@extra_version)

        assert_equal versions, versions.sort_by(&:position)
      end
      should "not duplicate versions" do
        versions = @rubygem.public_versions_with_extra_version(@first_version)

        assert_equal versions.count, versions.uniq.count
      end

      should "limit by version groups and include every build in those groups" do
        rubygem = create(:rubygem, name: "group-limit-test")
        latest_group = %w[ruby arm64-darwin x86_64-linux aarch64-linux x64-mingw-ucrt java].map do |platform|
          create(:version, rubygem: rubygem, number: "2.0.0", platform: platform, gem_platform: platform, position: 0)
        end
        older_versions = (1..5).map do |position|
          create(:version, rubygem: rubygem, number: "1.#{position}.0", position: position)
        end

        versions = rubygem.public_versions_with_extra_version

        assert_empty latest_group.map(&:reload) - versions
        assert_equal %w[2.0.0 1.5.0 1.4.0 1.3.0 1.2.0], versions.map(&:number).uniq
        refute_includes versions, older_versions.first.reload
      end

      should "include every build in the extra version group" do
        rubygem = create(:rubygem, name: "extra-group-test")
        5.times do |position|
          create(:version, rubygem: rubygem, number: "2.#{position}.0", position: position)
        end
        extra_group = %w[arm64-darwin x86_64-linux].map do |platform|
          create(:version, rubygem: rubygem, number: "1.0.0", platform: platform, gem_platform: platform, position: 10)
        end

        extra_group.each(&:reload)
        versions = rubygem.public_versions_with_extra_version(extra_group.first)

        assert_empty extra_group - versions
      end
    end

    context "#find_public_version" do
      setup do
        @version = create(:version,
          rubygem: @rubygem,
          number: "1.0.0",
          platform: "ruby",
          licenses: "MIT",
          info_checksum_v2: "1234567890")
        @jruby_version = create(:version,
          rubygem: @rubygem,
          number: "1.0.0",
          platform: "jruby",
          licenses: "MIT",
          info_checksum_v2: "1234567890")
      end

      should "return the most recently created version without platform" do
        assert_equal @jruby_version, @rubygem.find_public_version(@version.number)
      end

      should "return the ruby version with ruby platform" do
        assert_equal @version, @rubygem.find_public_version(@version.number, "ruby")
      end

      should "return the jruby version with jruby platform" do
        assert_equal @jruby_version, @rubygem.find_public_version(@version.number, "jruby")
      end

      should "return ruby if the jruby version is yanked" do
        @jruby_version.update!(indexed: false)

        assert_equal @version, @rubygem.find_public_version(@version.number)
      end

      should "return nil if all versions are yanked" do
        @rubygem.versions.update_all(indexed: false)

        assert_nil @rubygem.find_public_version(@version.number)
      end

      should "return nil if platform is not found" do
        assert_nil @rubygem.find_public_version(@version.number, "fake")
      end

      should "return nil if number is not found" do
        assert_nil @rubygem.find_public_version("42.42.42")
      end

      should "return nil if number is nil" do
        assert_nil @rubygem.find_public_version(nil)
      end

      should "not return a skinny ABI variant when no platform or ruby_abi is given" do
        create(:version, rubygem: @rubygem, number: @version.number, platform: "x86_64-linux", gem_platform: "x86_64-linux",
               required_ruby_version: "~> 3.2.0", required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.2",
               sha256: Digest::SHA2.base64digest("find-pub-1.0.0-x86_64-linux-3.2"))

        assert_equal @jruby_version, @rubygem.find_public_version(@version.number)
      end

      should "return nil when only skinny ABI variants exist and no ruby_abi is given" do
        @rubygem.versions.update_all(indexed: false)
        create(:version, rubygem: @rubygem, number: @version.number, platform: "x86_64-linux", gem_platform: "x86_64-linux",
               required_ruby_version: "~> 3.2.0", required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.2",
               sha256: Digest::SHA2.base64digest("find-pub-only-1.0.0-x86_64-linux-3.2"))

        assert_nil @rubygem.find_public_version(@version.number)
      end
    end

    should "update references in dependencies when destroyed" do
      @rubygem.save!
      dependency = create(:dependency, rubygem: @rubygem)

      @rubygem.destroy

      dependency.reload

      assert_nil dependency.rubygem_id
      assert_equal dependency.unresolved_name, @rubygem.name
    end

    should "allow destroying a gem with versions" do
      @rubygem.save!
      create(:ownership, rubygem: @rubygem)
      create(:version, rubygem: @rubygem)
      v2 = create(:version, rubygem: @rubygem)
      create(:deletion, version: v2)

      @rubygem.destroy!

      assert_predicate Rubygem.where(id: @rubygem.id), :none?
    end
  end

  context "with reverse dependencies" do
    setup do
      @dependency            = create(:rubygem)
      @gem_one               = create(:rubygem)
      @gem_two               = create(:rubygem)
      gem_three              = create(:rubygem)
      gem_four               = create(:rubygem)
      version_one            = create(:version, rubygem: @gem_one)
      version_two            = create(:version, rubygem: @gem_two)
      _version_three_latest  = create(:version, rubygem: gem_three, number: "1.0")
      version_three_earlier  = create(:version, rubygem: gem_three, number: "0.5")
      yanked_version         = create(:version, :yanked, rubygem: gem_four)

      create(:dependency, :runtime, version: version_one, rubygem: @dependency)
      create(:dependency, :development, version: version_two, rubygem: @dependency)
      create(:dependency, version: version_three_earlier, rubygem: @dependency)
      create(:dependency, version: yanked_version, rubygem: @dependency)
    end

    context "#reverse_dependencies" do
      should "return dependent gems of latest indexed version" do
        gem_list = @dependency.reverse_dependencies

        assert_equal 2, gem_list.size

        assert_includes gem_list, @gem_one
        assert_includes gem_list, @gem_two
        refute_includes gem_list, @gem_three
        refute_includes gem_list, @gem_four
      end
    end

    context "#reverse_runtime_dependencies" do
      should "return runtime dependent rubygems" do
        gem_list = @dependency.reverse_runtime_dependencies

        assert_equal 1, gem_list.size

        assert_includes gem_list, @gem_one
        refute_includes gem_list, @gem_two
      end
    end

    context "#reverse_development_dependencies" do
      should "return development dependent rubygems" do
        gem_list = @dependency.reverse_development_dependencies

        assert_equal 1, gem_list.size

        assert_includes gem_list, @gem_two
        refute_includes gem_list, @gem_one
      end
    end
  end

  context "with a rubygem" do
    setup do
      @rubygem = build(:rubygem, linkset: nil)
    end

    ["1337", "Snakes!"].each do |bad_name|
      should "not accept #{bad_name.inspect} as a name" do
        @rubygem.name = bad_name

        refute_predicate @rubygem, :valid?
        assert_match(/Name/, @rubygem.all_errors)
      end
    end

    should "not accept an Array as name" do
      @rubygem.name = ["zomg"]

      refute_predicate @rubygem, :valid?
    end

    should "return version errors in #all_errors" do
      @version = build(:version)
      @specification = gem_specification_from_gem_fixture("test-0.0.0")
      @specification.authors = [3]

      assert_raise ActiveRecord::RecordInvalid do
        @version.update_attributes_from_gem_specification!(@specification)
      end

      assert_equal "Authors must be an Array of Strings", @rubygem.all_errors(@version)
    end

    should "return array of author names in #authors_array" do
      @version = build(:version)

      assert_equal ["Joe User"], @version.authors_array
    end

    should "return more than one error joined for #all_errors" do
      @specification = gem_specification_from_gem_fixture("test-0.0.0")
      @specification.homepage = "badurl.com"
      @rubygem.name = "1337"

      refute_predicate @rubygem, :valid?
      @rubygem.linkset.update(home: @specification.homepage)

      assert_match "Name must include at least one letter, Home does not appear to be a valid URL",
        @rubygem.all_errors
    end

    context "with a user" do
      setup do
        @user = create(:user)
        @rubygem.save
      end

      should "be able to assign ownership when no owners exist" do
        @rubygem.create_ownership(@user)

        assert_equal @rubygem.reload.owners, [@user]
      end

      should "not be able to assign ownership when owners exist" do
        @new_user = create(:user)
        create(:ownership, rubygem: @rubygem, user: @new_user)
        @rubygem.create_ownership(@user)

        assert_equal @rubygem.reload.owners, [@new_user]
      end
    end

    context "with a user" do
      setup do
        @rubygem.save
        @user = create(:user)
      end

      should "be owned by a user in ownership" do
        create(:ownership, user: @user, rubygem: @rubygem)

        assert @rubygem.owned_by?(@user)
        refute_predicate @rubygem, :unowned?
      end

      should "be not owned if no ownerships" do
        assert_empty @rubygem.ownerships
        refute @rubygem.owned_by?(@user)
        assert_predicate @rubygem, :unowned?
      end

      should "be not owned if no user" do
        refute @rubygem.owned_by?(nil)
        assert_predicate @rubygem, :unowned?
      end
    end

    context "with a user that belongs to an organization" do
      setup do
        @owner = create(:user)
        @admin = create(:user)
        @maintainer = create(:user)
        @guest = create(:user)

        @organization = create(:organization, admins: [@admin], owners: [@owner], maintainers: [@maintainer], rubygems: [@rubygem])
      end

      should "be owned by organization user" do
        assert @rubygem.owned_by?(@owner)
        assert @rubygem.owned_by?(@admin)
        assert @rubygem.owned_by?(@maintainer)
        refute @rubygem.owned_by?(@guest)

        refute_predicate @rubygem, :unowned?
      end
    end

    context "with subscribed users" do
      setup do
        @subscribed_user   = create(:user)
        @unsubscribed_user = create(:user)
        create(:subscription, rubygem: @rubygem, user: @subscribed_user)
      end

      should "only fetch the subscribed users with #subscribers" do
        assert_contains @rubygem.subscribers, @subscribed_user
        assert_does_not_contain @rubygem.subscribers, @unsubscribed_user
      end
    end

    should "return name with version for #to_s" do
      @rubygem.save
      create(:version, number: "0.0.0", rubygem: @rubygem)

      assert_equal "#{@rubygem.name} (#{@rubygem.most_recent_version})", @rubygem.to_s
    end

    should "return name for #to_s if current version doesn't exist" do
      assert_equal @rubygem.name, @rubygem.to_s
    end

    should "return name as slug with only allowed characters" do
      @rubygem.name = "rails?!"

      assert_equal "rails", @rubygem.slug
    end

    should "return a bunch of json" do
      version = create(:version, rubygem: @rubygem)
      run_dep = create(:dependency, :runtime, version: version)
      dev_dep = create(:dependency, :development, version: version)

      hash = JSON.load(@rubygem.to_json)

      assert_equal @rubygem.name, hash["name"]
      assert_equal @rubygem.downloads, hash["downloads"]
      assert_equal @rubygem.most_recent_version.number, hash["version"]
      assert_equal @rubygem.most_recent_version.created_at.as_json, hash["version_created_at"]
      assert_equal @rubygem.most_recent_version.downloads_count, hash["version_downloads"]
      assert_equal @rubygem.most_recent_version.platform, hash["platform"]
      assert_nil hash.fetch("ruby_abi")
      assert_equal @rubygem.most_recent_version.authors, hash["authors"]
      assert_equal @rubygem.most_recent_version.info, hash["info"]
      assert_equal @rubygem.most_recent_version.metadata, hash["metadata"]
      assert_equal "#{Gemcutter::PROTOCOL}://#{Gemcutter::HOST}/gems/#{@rubygem.name}",
        hash["project_uri"]
      assert_equal "#{Gemcutter::PROTOCOL}://#{Gemcutter::HOST}/gems/" \
                   "#{@rubygem.most_recent_version.full_name}.gem", hash["gem_uri"]

      assert_equal JSON.load(dev_dep.to_json), hash["dependencies"]["development"].first
      assert_equal JSON.load(run_dep.to_json), hash["dependencies"]["runtime"].first
    end

    should "return a bunch of xml" do
      version = create(:version, rubygem: @rubygem)
      run_dep = create(:dependency, :runtime, version: version)
      dev_dep = create(:dependency, :development, version: version)

      doc = Nokogiri.parse(@rubygem.to_xml)

      assert_equal "rubygem",
        doc.root.name
      assert_equal @rubygem.name,
        doc.at_css("rubygem > name").content
      assert_equal @rubygem.downloads.to_s,
        doc.at_css("downloads").content
      assert_equal @rubygem.most_recent_version.number,
        doc.at_css("version").content
      assert_equal @rubygem.most_recent_version.downloads_count.to_s,
        doc.at_css("version-downloads").content
      assert_equal @rubygem.most_recent_version.authors,
        doc.at_css("authors").content
      assert_equal @rubygem.most_recent_version.info,
        doc.at_css("info").content
      assert_equal @rubygem.most_recent_version.metadata["foo"],
        doc.at_css("metadata foo").content
      assert_equal @rubygem.most_recent_version.sha256_hex,
        doc.at_css("sha").content
      assert_equal "#{Gemcutter::PROTOCOL}://#{Gemcutter::HOST}/gems/#{@rubygem.name}",
        doc.at_css("project-uri").content
      assert_equal "#{Gemcutter::PROTOCOL}://#{Gemcutter::HOST}/gems/" \
                   "#{@rubygem.most_recent_version.full_name}.gem", doc.at_css("gem-uri").content

      assert_equal dev_dep.name, doc.at_css("dependencies development dependency name").content
      assert_equal run_dep.name, doc.at_css("dependencies runtime dependency name").content
    end

    context "with metadata" do
      setup do
        @rubygem.linkset = build(:linkset)
        @version = create(:version, rubygem: @rubygem)
      end

      should "prefer metadata over links in JSON" do
        @version.update!(
          metadata: {
            "homepage_uri" => "http://example.com/home",
            "wiki_uri" => "http://example.com/wiki",
            "documentation_uri" => "http://example.com/docs",
            "mailing_list_uri" => "http://example.com/mail",
            "source_code_uri" => "http://example.com/code",
            "bug_tracker_uri" => "http://example.com/bugs",
            "changelog_uri" => "http://example.com/change",
            "funding_uri" => "http://example.com/funding"
          }
        )

        hash = MultiJSON.parse(@rubygem.to_json)

        assert_equal "http://example.com/home", hash["homepage_uri"]
        assert_equal "http://example.com/wiki", hash["wiki_uri"]
        assert_equal "http://example.com/docs", hash["documentation_uri"]
        assert_equal "http://example.com/mail", hash["mailing_list_uri"]
        assert_equal "http://example.com/code", hash["source_code_uri"]
        assert_equal "http://example.com/bugs", hash["bug_tracker_uri"]
        assert_equal "http://example.com/change", hash["changelog_uri"]
        assert_equal "http://example.com/funding", hash["funding_uri"]
      end

      should "return version documentation url if metadata and linkset docs is empty" do
        @version.update!(metadata: {})
        @rubygem.linkset.update_attribute(:docs, "")

        hash = JSON.load(@rubygem.to_json)

        assert_equal "https://www.rubydoc.info/gems/#{@rubygem.name}/#{@version.number}", hash["documentation_uri"]
      end
    end

    context "with a linkset" do
      setup do
        @rubygem = build(:rubygem)
        @version = create(:version, rubygem: @rubygem)
      end

      should "return a bunch of JSON" do
        hash = JSON.load(@rubygem.to_json)

        assert_equal @rubygem.linkset.home, hash["homepage_uri"]
        assert_equal @rubygem.linkset.wiki, hash["wiki_uri"]
        assert_equal @rubygem.linkset.docs, hash["documentation_uri"]
        assert_equal @rubygem.linkset.mail, hash["mailing_list_uri"]
        assert_equal @rubygem.linkset.code, hash["source_code_uri"]
        assert_equal @rubygem.linkset.bugs, hash["bug_tracker_uri"]
      end

      should "return version documentation uri if linkset docs is empty" do
        @rubygem.linkset.docs = ""
        hash = JSON.load(@rubygem.to_json)

        assert_equal "https://www.rubydoc.info/gems/#{@rubygem.name}/#{@version.number}", hash["documentation_uri"]
      end

      should "return a bunch of XML" do
        doc = Nokogiri.parse(@rubygem.to_xml)

        assert_equal @rubygem.linkset.home, doc.at_css("homepage-uri").content
        assert_equal @rubygem.linkset.wiki, doc.at_css("wiki-uri").content
        assert_equal @rubygem.linkset.docs, doc.at_css("documentation-uri").content
        assert_equal @rubygem.linkset.mail, doc.at_css("mailing-list-uri").content
        assert_equal @rubygem.linkset.code, doc.at_css("source-code-uri").content
        assert_equal @rubygem.linkset.bugs, doc.at_css("bug-tracker-uri").content
      end
    end
  end

  context "with some rubygems" do
    setup do
      @rubygem_without_version = create(:rubygem)
      @rubygem_with_version = create(:rubygem)
      @rubygem_with_versions = create(:rubygem)

      create(:version, rubygem: @rubygem_with_version)
      create_list(:version, 3, rubygem: @rubygem_with_versions)

      @owner = create(:user)
      create(:ownership, rubygem: @rubygem_with_version, user: @owner)
      create(:ownership, rubygem: @rubygem_with_versions, user: @owner)
    end

    should "return only gems with one version" do
      refute_includes Rubygem.with_one_version, @rubygem_without_version
      assert_includes Rubygem.with_one_version, @rubygem_with_version
      refute_includes Rubygem.with_one_version, @rubygem_with_versions
    end

    should "return only gems with versions for #with_versions" do
      refute_includes Rubygem.with_versions, @rubygem_without_version
      assert_includes Rubygem.with_versions, @rubygem_with_version
      assert_includes Rubygem.with_versions, @rubygem_with_versions
    end

    should "return only gems without versions for #without_versions" do
      assert_includes Rubygem.without_versions, @rubygem_without_version
      refute_includes Rubygem.without_versions, @rubygem_with_version
      refute_includes Rubygem.without_versions, @rubygem_with_versions
    end

    should "be hosted or not" do
      refute_predicate @rubygem_without_version, :hosted?
      assert_predicate @rubygem_with_version, :hosted?
    end

    context "when yanking the last version of a gem with an owner" do
      setup do
        @rubygem_with_version.versions.first.update! indexed: false
      end

      should "still be owned" do
        assert @rubygem_with_version.owned_by?(@owner)
      end

      should "no longer be indexed" do
        assert_predicate @rubygem_with_version.versions.indexed.count, :zero?
      end
    end

    context "when yanking one of many versions of a gem" do
      setup do
        @rubygem_with_versions.versions.first.update! indexed: false
      end

      should "remain owned" do
        refute_predicate @rubygem_with_versions.reload, :unowned?
      end
      should "then know there is a yanked version" do
        assert_predicate @rubygem_with_versions, :yanked_versions?
      end
    end
  end

  context "with some gems and some that don't have versions" do
    setup do
      @thin = create(:rubygem, name: "thin", created_at: 1.year.ago,  downloads: 20)
      @rake = create(:rubygem, name: "rake", created_at: 1.month.ago, downloads: 10)
      @json = create(:rubygem, name: "json", created_at: 1.week.ago,  downloads: 5)
      @thor = create(:rubygem, name: "thor", created_at: 2.days.ago,  downloads: 3)
      @rack = create(:rubygem, name: "rack", created_at: 1.day.ago,   downloads: 2)
      @dust = create(:rubygem, name: "dust", created_at: 3.days.ago,  downloads: 1)
      @haml = create(:rubygem, name: "haml")
      @new = build(:rubygem)

      @gems = [@thin, @rake, @json, @thor, @rack, @dust]
      @gems.each { |g| create(:version, rubygem: g) }
    end

    should "be pushable if gem is a new record" do
      assert_predicate @new, :pushable?
    end

    context "gem has no versions" do
      should "be pushable if gem is less than one month old" do
        assert_predicate @haml, :pushable?
      end

      should "be pushable if gem was yanked more than 100 days ago" do
        @haml.update(created_at: 101.days.ago, updated_at: 101.days.ago)

        assert_predicate @haml, :pushable?
      end

      should "not be pushable if gem is older than a month and yanked less than 100 days ago" do
        @haml.update(created_at: 99.days.ago, updated_at: 99.days.ago)

        refute_predicate @haml, :pushable?
      end

      should "not be pushable if the name is under a reserved prefix" do
        @haml.update(created_at: 101.days.ago, updated_at: 101.days.ago)
        create(:prefix_reservation, prefix: "ham")

        refute_predicate @haml, :pushable?
      end
    end

    should "be pushable if it is a new record under a reserved prefix" do
      create(:prefix_reservation, prefix: "ham")

      assert_predicate build(:rubygem, name: "haml-new"), :pushable?
    end

    should "not be pushable if it has versions" do
      refute_predicate @thin, :pushable?
    end

    context "gem has only unindexed versions" do
      should "be pushable if the versions were yanked" do
        create(:version, :yanked, rubygem: @haml, yanked_at: 1.minute.ago)

        assert_predicate @haml, :pushable?
      end

      should "not be pushable while a push is unfinished" do
        create(:version, rubygem: @haml, indexed: false, created_at: (Version::PUSH_GRACE_PERIOD - 1.minute).ago)

        refute_predicate @haml, :pushable?
      end

      should "be pushable once an unfinished push is past the grace period" do
        create(:version, rubygem: @haml, indexed: false, created_at: (Version::PUSH_GRACE_PERIOD + 1.minute).ago)

        assert_predicate @haml, :pushable?
      end
    end

    should "only return the latest gems with versions" do
      assert_equal [@rack, @thor, @dust, @json, @rake],        Rubygem.latest
      assert_equal [@rack, @thor, @dust, @json, @rake, @thin], Rubygem.latest(6)
    end

    should "only latest downloaded versions" do
      assert_equal [@thin, @rake, @json, @thor, @rack],        Rubygem.downloaded
      assert_equal [@thin, @rake, @json, @thor, @rack, @dust], Rubygem.downloaded(6)
    end

    context ".total_count" do
      setup { @expected_total = 6 }

      should "give a count of only rubygems with versions" do
        assert_equal @expected_total, Rubygem.total_count
      end
    end
  end

  context "when some gems exist with titles and versions" do
    setup do
      @apple_pie = create(:rubygem, name: "apple", downloads: 1)
      create(:version, description: "pie", rubygem: @apple_pie)

      @apple_crisp = create(:rubygem, name: "apple_crisp", downloads: 10)
      create(:version, description: "pie", rubygem: @apple_crisp)

      @orange_julius = create(:rubygem, name: "orange")
      create(:version, description: "julius", rubygem: @orange_julius)
    end

    context "#legacy_search" do
      should "find rubygems by name" do
        assert_includes Rubygem.legacy_search("apple"), @apple_pie
        assert_includes Rubygem.legacy_search("orange"), @orange_julius

        refute_includes Rubygem.legacy_search("apple"), @orange_julius
        refute_includes Rubygem.legacy_search("orange"), @apple_pie
      end

      should "find rubygems by name with extra spaces" do
        assert_includes Rubygem.legacy_search("apple  "), @apple_pie
        assert_includes Rubygem.legacy_search("orange   "), @orange_julius
        assert_equal Rubygem.legacy_search("apple"), Rubygem.legacy_search("apple ")

        refute_includes Rubygem.legacy_search("apple  "), @orange_julius
        refute_includes Rubygem.legacy_search("orange   "), @apple_pie
      end

      should "find rubygems case insensitively" do
        assert_includes Rubygem.legacy_search("APPLE"), @apple_pie
      end

      should "find rubygems with missing punctuation" do
        assert_includes Rubygem.legacy_search("apple crisp"), @apple_crisp
        refute_includes Rubygem.legacy_search("apple crisp"), @apple_pie
      end

      should "sort results by number of downloads, descending" do
        assert_equal [@apple_crisp, @apple_pie], Rubygem.legacy_search("apple")
      end
    end

    should "find exact match by name on #name_is" do
      assert_equal @apple_crisp, Rubygem.name_is("apple_crisp").first
    end

    should "find exact match by name with extra spaces on #name_is" do
      assert_equal @apple_crisp, Rubygem.name_is("apple_crisp ").first
    end
  end

  context ".name_starts_with" do
    setup do
      @alpha = create(:rubygem, name: "alpha")
      create(:version, rubygem: @alpha)
      @alpha_upper = create(:rubygem, name: "Alpha-ext")
      create(:version, rubygem: @alpha_upper)
      @unindexed_alpha = create(:rubygem, name: "alpha-yanked", indexed: false)
      @beta = create(:rubygem, name: "beta")
      create(:version, rubygem: @beta)
      @dash = build(:rubygem, name: "-alpha", indexed: true).tap { |g| g.save!(validate: false) }
      @underscore = build(:rubygem, name: "_alpha", indexed: true).tap { |g| g.save!(validate: false) }
    end

    should "match a single letter case-insensitively and exclude leading punctuation" do
      assert_equal [@alpha, @alpha_upper, @unindexed_alpha].map(&:name).sort,
        Rubygem.name_starts_with("a").pluck(:name).sort
      assert_equal [@alpha, @alpha_upper, @unindexed_alpha].map(&:name).sort,
        Rubygem.name_starts_with("A").pluck(:name).sort
    end

    should "filter indexed gems in name order for .letter" do
      expected = Rubygem.where(id: [@alpha.id, @alpha_upper.id]).order(name: :asc).to_a

      assert_equal expected, Rubygem.letter("a").to_a
      assert_equal expected, Rubygem.letter("A").to_a
    end

    should "match multi-character prefixes case-insensitively" do
      assert_equal [@alpha_upper], Rubygem.name_starts_with("alpha-e").to_a
      assert_equal [@alpha_upper], Rubygem.name_starts_with("ALPHA-E").to_a
    end

    should "preserve LIKE wildcard and escaped wildcard behavior" do
      assert_equal [@underscore], Rubygem.name_starts_with(ActiveRecord::Base.sanitize_sql_like("_")).to_a
      assert_equal [@dash], Rubygem.name_starts_with("-").to_a
      assert_equal 6, Rubygem.name_starts_with("").count
      assert_equal 6, Rubygem.name_starts_with("%").count
    end

    should "use index_rubygems_on_first_letter_indexed_and_name for .letter without filtering non-matching rows" do
      now = Time.current
      Rubygem.insert_all!(
        Array.new(200) { |i| { name: format("m_gem_%03d", i), indexed: true, created_at: now, updated_at: now } }
      )
      zebra = create(:rubygem, name: "Zebra")
      create(:version, rubygem: zebra)
      zeta = create(:rubygem, name: "zeta")
      create(:version, rubygem: zeta)

      sql = Rubygem.letter("Z").limit(30).to_sql
      plan = ActiveRecord::Base.connection.transaction(requires_new: true) do
        ActiveRecord::Base.connection.execute("ANALYZE rubygems")
        ActiveRecord::Base.connection.execute("SET LOCAL enable_seqscan = off")
        JSON.parse(ActiveRecord::Base.connection.select_value("EXPLAIN (ANALYZE, FORMAT JSON) #{sql}"))
      end

      index_names = []
      rows_removed = 0
      walk = lambda do |node|
        index_names << node["Index Name"] if node["Index Name"]
        rows_removed += node["Rows Removed by Filter"].to_i
        Array(node["Plans"]).each(&walk)
      end
      walk.call(plan.first["Plan"])

      assert_includes index_names, "index_rubygems_on_first_letter_indexed_and_name"
      assert_equal 0, rows_removed
      assert_equal Rubygem.where(id: [zebra.id, zeta.id]).order(name: :asc).to_a, Rubygem.letter("Z").to_a
    end
  end

  context "building a new Rubygem" do
    context "from a Gem::Specification with no dependencies" do
      setup do
        @specification = gem_specification_from_gem_fixture("test-0.0.0")
        @rubygem       = Rubygem.new(name: @specification.name)
        @version       = @rubygem.find_or_initialize_version_from_spec(@specification)
        @version.sha256 = Digest::SHA256.base64digest("dummy")
        @rubygem.update_attributes_from_gem_specification!(@version, @specification)
      end

      should "create a rubygem and associated records" do
        refute_predicate @rubygem, :new_record?
        assert_predicate @rubygem.versions, :present?
      end
    end

    context "from a Gem::Specification with metadata with links" do
      include ActiveJob::TestHelper

      setup do
        @specification = new_gemspec("test", "1.0.0", "A summary", "ruby") do |s|
          s.metadata = {
            "funding_uri" => "https://example.com/",
            "documentation_uri" => "https://example.com/docs",
            "mailing_list_uri" => "http://example.com/mailing_list",
            "wiki_uri" => "https://example.com/",
            "homepage_uri" => "https://example.com/test"
          }
        end

        @rubygem       = Rubygem.new(name: @specification.name)
        @version       = @rubygem.find_or_initialize_version_from_spec(@specification)
        @version.sha256 = Digest::SHA256.base64digest("dummy")
        @rubygem.update_attributes_from_gem_specification!(@version, @specification)
      end

      should "create link verification records" do
        assert_equal ["http://example.com/mailing_list", "https://example.com/", "https://example.com/docs", "https://example.com/test"],
                     @rubygem.link_verifications.pluck(:uri).sort
      end

      should "enqueue link verification jobs" do
        assert_enqueued_with job: VerifyLinkJob,
          args: [link_verification: @rubygem.link_verifications.for_uri("https://example.com/docs").sole]
        assert_enqueued_with job: VerifyLinkJob,
          args: [link_verification: @rubygem.link_verifications.for_uri("https://example.com/test").sole]
        assert_enqueued_with job: VerifyLinkJob,
          args: [link_verification: @rubygem.link_verifications.for_uri("https://example.com/").sole]
        assert_enqueued_jobs 3, only: VerifyLinkJob
      end
    end

    context "from a Gem::Specification with dependencies on unknown gems" do
      setup do
        @specification = gem_specification_from_gem_fixture("with_dependencies-0.0.0")
        @rubygem       = Rubygem.new(name: @specification.name)
        @version       = @rubygem.find_or_initialize_version_from_spec(@specification)
        @version.sha256 = Digest::SHA256.base64digest("dummy")
      end

      should "save the gem" do
        @rubygem.update_attributes_from_gem_specification!(@version, @specification)

        assert Rubygem.find_by_name("with_dependencies")
        assert_nil Rubygem.find_by_name("thoughtbot-shoulda")
        assert_nil Rubygem.find_by_name("rake")

        assert_equal %w[rake thoughtbot-shoulda],
          @version.dependencies.map(&:unresolved_name).sort
      end
    end

    context "that was previous an unresolved dependency" do
      setup do
        @specification = gem_specification_from_gem_fixture("with_dependencies-0.0.0")
        @rubygem       = Rubygem.new(name: @specification.name)
        @version       = @rubygem.find_or_initialize_version_from_spec(@specification)
        @version.sha256 = Digest::SHA256.base64digest("dummy")

        @rubygem.update_attributes_from_gem_specification!(@version, @specification)

        @rack_dep = @version.dependencies.find_by(unresolved_name: "rake")
      end

      should "update the dependency" do
        rubygem = Rubygem.create(name: "rake")

        dependency = Dependency.find_by_id(@rack_dep.id)

        assert_nil dependency.unresolved_name
        assert_equal rubygem, dependency.rubygem
      end
    end

    context "from a Gem::Specification with pre-existing dependencies" do
      setup do
        @specification = gem_specification_from_gem_fixture("with_dependencies-0.0.0")
        Rubygem.create(name: "thoughtbot-shoulda")
        Rubygem.create(name: "rake")

        @rubygem       = Rubygem.new(name: @specification.name)
        @version       = @rubygem.find_or_initialize_version_from_spec(@specification)
        @version.sha256 = Digest::SHA256.base64digest("dummy")
      end

      should "save the gem" do
        @rubygem.update_attributes_from_gem_specification!(@version, @specification)

        refute_predicate @rubygem, :new_record?
        refute_predicate @version, :new_record?
        assert_equal 1, @rubygem.versions.count
        assert_equal 1, @rubygem.versions_count
        assert_equal 2, @version.dependencies.count
        assert Rubygem.exists?(name: "thoughtbot-shoulda")
        assert Rubygem.exists?(name: "rake")
      end
    end

    context "from a Gem:Specification of older version" do
      setup do
        linkset  = create(:linkset, home: "http://latest.com")
        @rubygem = create(:rubygem, name: "test", number: "1.0.0", linkset: linkset)
        gemspec  = new_gemspec("test", "0.0.1", "test", "ruby") { |spec| spec.homepage = "http://test.com" }
        version  = @rubygem.find_or_initialize_version_from_spec(gemspec)
        @rubygem.update_attributes_from_gem_specification!(version, gemspec)
      end

      should "not update linkset" do
        assert_equal "http://latest.com", @rubygem.linkset.home
      end
    end
  end

  context "#protected_days" do
    setup do
      @rubygem = create(:rubygem)
    end

    should "return 100 days left of gem namespace protection after 0 days" do
      assert_equal 100, @rubygem.protected_days
    end

    should "return 1 day left of gem namespace protection after 99 days" do
      @rubygem.update_attribute(:updated_at, 99.days.ago)

      assert_equal 1, @rubygem.protected_days
    end

    should "return 0 days left of gem namespace protection after protected time has passed" do
      @rubygem.update_attribute(:updated_at, 101.days.ago)

      assert_equal 0, @rubygem.protected_days

      @rubygem.update_attribute(:updated_at, 103.days.ago)

      assert_equal 0, @rubygem.protected_days
    end
  end

  context "#release_reserved_namespace!" do
    setup do
      @rubygem = create(:rubygem)
      @rubygem.release_reserved_namespace!
    end

    should "update set `updated_at` to 101 days ago" do
      freeze_time

      assert_in_delta 101.days.ago, @rubygem.updated_at, 5.seconds
    end
  end

  context ".sorted_by" do
    setup do
      # Created out of name order so an unordered tie would not come back sorted by luck.
      @charlie = create(:rubygem, name: "charlie", downloads: 10)
      @bravo = create(:rubygem, name: "bravo", downloads: 30)
      @alpha = create(:rubygem, name: "alpha", downloads: 10)
      create(:version, rubygem: @alpha, created_at: 1.day.ago)
      create(:version, rubygem: @charlie, created_at: 2.days.ago)
      create(:version, rubygem: @bravo, created_at: 3.days.ago)
      # A yanked release is not a publish, and touching the gem is not one either.
      create(:version, rubygem: @bravo, created_at: 1.hour.ago, indexed: false)
      @charlie.touch
    end

    should "order by name" do
      assert_equal [@alpha, @bravo, @charlie], Rubygem.sorted_by("name").to_a
    end

    should "order by downloads, breaking ties by name" do
      tied = %w[foxtrot delta hotel echo golf].map { |name| create(:rubygem, name:, downloads: 10) }

      assert_equal [@bravo, @alpha, @charlie, *tied.sort_by(&:name)], Rubygem.sorted_by("downloads").to_a
    end

    should "order by the latest indexed version, newest first" do
      assert_equal [@alpha, @charlie, @bravo], Rubygem.sorted_by("recent").to_a
    end

    should "put gems without indexed versions last when ordering by recent" do
      unpublished = create(:rubygem, name: "aaa-unpublished")

      assert_equal unpublished, Rubygem.sorted_by("recent").to_a.last
    end

    should "reject an unknown sort" do
      assert_raises(ArgumentError) { Rubygem.sorted_by("downloads; DROP TABLE rubygems") }
    end
  end

  context "with downloaded gems and versions created at specific times" do
    setup do
      @rubygem1 = create(:rubygem, downloads: 10)
      @rubygem2 = create(:rubygem, downloads: 20)
      @rubygem3 = create(:rubygem, downloads: 30)
      create(:version, rubygem: @rubygem1, created_at: (Gemcutter::NEWS_DAYS_LIMIT - 2.days).ago)
      create(:version, rubygem: @rubygem2, created_at: (Gemcutter::NEWS_DAYS_LIMIT - 1.day).ago)
      create(:version, rubygem: @rubygem3, created_at: (Gemcutter::POPULAR_DAYS_LIMIT + 1.day).ago)
    end

    context ".news" do
      setup do
        @news = Rubygem.news(Gemcutter::NEWS_DAYS_LIMIT)
      end

      should "not include gems updated prior to Gemcutter::NEWS_DAYS_LIMIT days ago" do
        refute_includes @news, @rubygem3
      end

      should "order by created_at of gem version" do
        expected_order = [@rubygem1, @rubygem2]

        assert_equal expected_order, @news
      end
    end

    context ".popular" do
      setup do
        @popular_gems = Rubygem.popular(Gemcutter::POPULAR_DAYS_LIMIT)
      end

      should "not include gems updated prior to Gemcutter::POPULAR_DAYS_LIMIT days ago" do
        refute_includes @popular_gems, @rubygem3
      end

      should "order by number of downloads" do
        expected_order = [@rubygem2, @rubygem1]

        assert_equal expected_order, @popular_gems
      end
    end
  end

  context ".most_depended_on_counts" do
    setup do
      @json = create(:rubygem, number: "1.0.0")
      @rack = create(:rubygem, number: "1.0.0")
      rspec = create(:rubygem, number: "1.0.0")

      # json: three distinct dependents, one of which depends from two platform
      # builds of its latest release (must count once).
      multi_platform = create(:rubygem)
      %w[ruby java].each do |platform|
        create(:dependency, :runtime, rubygem: @json, version: create(:version, rubygem: multi_platform, number: "1.0.0", platform:))
      end
      create_list(:dependency, 2, :runtime, rubygem: @json)

      # rack: two dependents through latest releases...
      create_list(:dependency, 2, :runtime, rubygem: @rack)
      # ...plus ones that must not count: an older release and a yanked release.
      moved_on = create(:rubygem)
      create(:dependency, :runtime, rubygem: @rack, version: create(:version, rubygem: moved_on, number: "1.0.0"))
      create(:version, rubygem: moved_on, number: "2.0.0")
      create(:dependency, :runtime, rubygem: @rack, version: create(:version, :yanked))

      # rspec: the most dependents, but only as a development dependency.
      create_list(:dependency, 4, :development, rubygem: rspec)
    end

    should "count distinct gems whose latest release depends on each gem at runtime, highest first" do
      assert_equal [[@json.id, 3], [@rack.id, 2]], Rubygem.most_depended_on_counts.to_a
    end

    should "agree with the per-gem reverse runtime dependency count" do
      counts = Rubygem.most_depended_on_counts

      assert_equal @json.unique_reverse_runtime_dependencies.count, counts[@json.id]
      assert_equal @rack.unique_reverse_runtime_dependencies.count, counts[@rack.id]
    end

    should "respect the limit" do
      assert_equal({ @json.id => 3 }, Rubygem.most_depended_on_counts(1))
    end

    should "exclude unindexed target gems before taking the limit" do
      yanked = create(:rubygem)
      create(:version, :yanked, rubygem: yanked)
      create_list(:dependency, 4, :runtime, rubygem: yanked)

      assert_equal [[@json.id, 3], [@rack.id, 2]], Rubygem.most_depended_on_counts(2).to_a
    end
  end

  context "unconfirmed ownership" do
    setup do
      @rubygem               = create(:rubygem)
      @confirmed_owner       = create(:user)
      @unconfirmed_owner     = create(:user)
      @unconfirmed_ownership = create(:ownership, :unconfirmed, rubygem: @rubygem, user: @unconfirmed_owner)

      create(:ownership, rubygem: @rubygem, user: @confirmed_owner)
    end

    context "#unconfirmed_ownerships" do
      should "return only unconfirmed ownerships" do
        assert_equal [@unconfirmed_ownership], @rubygem.unconfirmed_ownerships
      end
    end

    context "#unconfirmed_ownership?" do
      should "return false when user is confirmed owner" do
        refute @rubygem.unconfirmed_ownership?(@confirmed_owner)
      end

      should "return true when user is unconfirmed owner" do
        assert @rubygem.unconfirmed_ownership?(@unconfirmed_owner)
      end
    end
  end

  context ".mfa_recommended scope" do
    should "not return gems with fewer downloads than the recommended threshold" do
      rubygem = create(:rubygem)
      GemDownload.increment(
        Rubygem::MFA_RECOMMENDED_THRESHOLD,
        rubygem_id: rubygem.id
      )

      assert_empty Rubygem.mfa_recommended
    end

    should "return gems with more downloads than the recommended threshold" do
      rubygem = create(:rubygem)
      GemDownload.increment(
        Rubygem::MFA_RECOMMENDED_THRESHOLD + 1,
        rubygem_id: rubygem.id
      )

      refute_empty Rubygem.mfa_recommended
    end
  end

  context ".mfa_required scope" do
    should "not return gems with fewer downloads than the required threshold" do
      rubygem = create(:rubygem)
      GemDownload.increment(
        Rubygem::MFA_REQUIRED_THRESHOLD,
        rubygem_id: rubygem.id
      )

      assert_empty Rubygem.mfa_required
    end

    should "return gems with more downloads than the required threshold" do
      rubygem = create(:rubygem)
      GemDownload.increment(
        Rubygem::MFA_REQUIRED_THRESHOLD + 1,
        rubygem_id: rubygem.id
      )

      assert_includes Rubygem.mfa_required, rubygem
    end
  end

  context "#mfa_requirement_satisfied_for?" do
    setup do
      @rubygem = create(:rubygem)
      @owner   = create(:user)
      create(:ownership, user: @owner, rubygem: @rubygem)
    end

    context "rubygems_mfa_required is set" do
      setup do
        metadata = { "rubygems_mfa_required" => "true" }
        create(:version, rubygem: @rubygem, number: "1.0.0", metadata: metadata)
      end

      should "not be satisfied if owner has not enabled mfa" do
        refute @rubygem.mfa_requirement_satisfied_for?(@owner)
      end

      should "be satisfied if owner has enabled mfa" do
        @owner.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)

        assert @rubygem.mfa_requirement_satisfied_for?(@owner)
      end
    end

    context "rubygems_mfa_required is unset for latest version" do
      setup do
        create(:version, rubygem: @rubygem, number: "1.0.0")
      end

      should "be satisfied" do
        assert @rubygem.mfa_requirement_satisfied_for?(@owner)
      end

      context "rubygems_mfa_required was set for older version" do
        setup do
          metadata = { "rubygems_mfa_required" => "true" }
          create(:version, rubygem: @rubygem, number: "0.0.9", metadata: metadata)
        end

        should "be satisfied" do
          assert @rubygem.mfa_requirement_satisfied_for?(@owner)
        end
      end
    end
  end

  context "#version_manifest" do
    should "return a VersionManifest for the given version number" do
      rubygem = build(:rubygem)

      assert_equal VersionManifest.new(gem: rubygem.name, number: "0.1.0"), rubygem.version_manifest("0.1.0")
    end

    should "return a VersionManifest for the given version number and platform" do
      rubygem = build(:rubygem)

      assert_equal VersionManifest.new(gem: rubygem.name, number: "0.1.0", platform: "jruby"), rubygem.version_manifest("0.1.0", "jruby")
    end

    should "return a content-addressed VersionManifest when content_address is given" do
      rubygem = build(:rubygem)

      assert_equal VersionManifest.new(gem: rubygem.name, number: "0.1.0", content_address: "1c616c4a"),
                   rubygem.version_manifest("0.1.0", "x86_64-linux", content_address: "1c616c4a")
    end
  end

  context "#yank_versions!" do
    setup do
      @rubygem = create(:rubygem)
      @another_rubygem = create(:rubygem)
      @version_one = create(:version, rubygem: @rubygem)
      @version_two = create(:version, rubygem: @rubygem)
      @version_three = create(:version, rubygem: @rubygem)
      @anoher_gem_version = create(:version, rubygem: @another_rubygem)
      create(:user, email: "security@rubygems.org")
    end

    should "yank all versions if no version_id passed" do
      @rubygem.yank_versions!
      @version_one.reload
      @version_two.reload
      @version_three.reload

      assert_predicate @version_one, :yanked?
      assert_predicate @version_two, :yanked?
      assert_predicate @version_three, :yanked?
    end

    should "yank a version" do
      @rubygem.yank_versions!(version_id: @version_one.id)
      @version_one.reload
      @version_two.reload
      @version_three.reload

      assert_predicate @version_one, :yanked?
      refute_predicate @version_two, :yanked?
      refute_predicate @version_three, :yanked?
    end
  end

  context "#owned_by_with_role?" do
    setup do
      @rubygem = create(:rubygem)
      @owner = create(:user)
    end

    context "when the user is not an owner of a gem" do
      should "return false" do
        refute @rubygem.owned_by_with_role?(@owner, :maintainer)
      end
    end

    context "when the user is an owner of a gem" do
      setup do
        @ownership = create(:ownership, user: @owner, rubygem: @rubygem)
      end

      should "return true" do
        assert @rubygem.owned_by_with_role?(@owner, :maintainer)
      end
    end

    context "when the role is less than the given value" do
      setup do
        @ownership = create(:ownership, user: @owner, rubygem: @rubygem, role: :maintainer)
      end

      should "return false" do
        refute @rubygem.owned_by_with_role?(@owner, :owner)
      end
    end

    context "when the role is more than the given value" do
      setup do
        @ownership = create(:ownership, user: @owner, rubygem: @rubygem, role: :owner)
      end

      should "return true" do
        assert @rubygem.owned_by_with_role?(@owner, :maintainer)
      end
    end

    context "when the role is equal to the given role" do
      setup do
        @ownership = create(:ownership, user: @owner, rubygem: @rubygem, role: :owner)
      end

      should "return true" do
        assert @rubygem.owned_by_with_role?(@owner, :owner)
      end
    end

    context "when the given role does not exist" do
      should "not raise an argument" do
        refute @rubygem.owned_by_with_role?(@owner, :nonexistent_role)
      end
    end
  end
end
