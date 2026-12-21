# frozen_string_literal: true

require "test_helper"

class VersionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  should belong_to :rubygem
  should have_many :dependencies

  context "#as_json" do
    setup do
      @version = build(:version, summary: "some words", created_at: Time.now.in_time_zone)
    end

    should "only have relevant API fields" do
      json = @version.as_json

      fields = %w[number built_at summary description authors platform
                  ruby_version rubygems_version prerelease ruby_abi downloads_count licenses
                  requirements sha spec_sha metadata created_at]

      assert_equal fields.sort, json.keys.sort
      assert_equal @version.authors, json["authors"]
      assert_equal @version.built_at.as_json, json["built_at"]
      assert_equal @version.created_at.as_json, json["created_at"]
      assert_equal @version.description, json["description"]
      assert_equal @version.downloads_count, json["downloads_count"]
      assert_equal @version.metadata, json["metadata"]
      assert_equal @version.number, json["number"]
      assert_equal @version.platform, json["platform"]
      assert_equal @version.prerelease, json["prerelease"]
      assert_equal @version.required_rubygems_version, json["rubygems_version"]
      assert_equal @version.required_ruby_version, json["ruby_version"]
      assert_equal @version.summary, json["summary"]
      assert_equal @version.licenses, json["licenses"]
      assert_equal @version.requirements, json["requirements"]
    end
  end

  context "#to_xml" do
    setup do
      @version = build(:version)
    end

    should "only have relevant API fields" do
      xml = Nokogiri.parse(@version.to_xml)
      fields = %w[number built-at summary description authors platform
                  ruby-version rubygems-version prerelease ruby-abi downloads-count licenses
                  requirements sha spec-sha metadata created-at]

      assert_equal fields.map(&:to_s).sort,
        xml.root.children.map(&:name).reject { |t| t == "text" }.sort
      assert_equal @version.authors, xml.at_css("authors").content
      assert_equal @version.built_at.iso8601, xml.at_css("built-at").content
      assert_equal @version.description, xml.at_css("description").content
      assert_equal @version.downloads_count, xml.at_css("downloads-count").content.to_i
      assert_equal @version.metadata["foo"], xml.at_css("metadata foo").content
      assert_equal @version.number, xml.at_css("number").content
      assert_equal @version.platform, xml.at_css("platform").content
      assert_equal @version.prerelease.to_s, xml.at_css("prerelease").content
      assert_equal @version.required_rubygems_version, xml.at_css("rubygems-version").content
      assert_equal @version.required_ruby_version, xml.at_css("ruby-version").content
      assert_equal @version.summary.to_s, xml.at_css("summary").content
      assert_equal @version.licenses, xml.at_css("licenses").content
      assert_equal @version.requirements, xml.at_css("requirements").content
      assert_equal(
        @version.created_at.to_i,
        xml.at_css("created-at").content.to_time(:utc).to_i
      )
    end
  end

  context ".most_recent" do
    setup do
      @gem = create(:rubygem)
    end

    should "return most recently created version for versions with multiple non-ruby platforms" do
      create(:version, rubygem: @gem, number: "0.1", platform: "linux")
      @most_recent = create(:version, rubygem: @gem, number: "0.2", platform: "universal-rubinius")
      create(:version, rubygem: @gem, number: "0.1", platform: "mswin32")

      assert_equal @most_recent, @gem.most_recent_version
    end
  end

  context ".reverse_dependencies" do
    setup do
      @dep_rubygem = create(:rubygem)
      @gem_one = create(:rubygem)
      @gem_two = create(:rubygem)
      @gem_three = create(:rubygem)
      @version_one_latest = create(:version, rubygem: @gem_one, number: "0.2")
      @version_one_earlier = create(:version, rubygem: @gem_one, number: "0.1")
      @version_two_latest = create(:version, rubygem: @gem_two, number: "1.0")
      @version_two_earlier = create(:version, rubygem: @gem_two, number: "0.5")
      @version_three = create(:version, rubygem: @gem_three, number: "1.7")

      @version_one_latest.dependencies << create(:dependency,
        version: @version_one_latest,
        rubygem: @dep_rubygem)
      @version_two_earlier.dependencies << create(:dependency,
        version: @version_two_earlier,
        rubygem: @dep_rubygem)
      @version_three.dependencies << create(:dependency,
        version: @version_three,
        rubygem: @dep_rubygem)
    end

    should "return all depended gem versions" do
      version_list = Version.reverse_dependencies(@dep_rubygem.name)

      assert_equal 3, version_list.size

      assert_includes version_list, @version_one_latest
      assert_includes version_list, @version_two_earlier
      assert_includes version_list, @version_three
      refute_includes version_list, @version_one_earlier
      refute_includes version_list, @version_two_latest
    end
  end

  context "updated gems" do
    setup do
      @existing_gem = create(:rubygem)
      @second = create(:version, rubygem: @existing_gem, created_at: 1.day.ago)
      @fourth = create(:version, rubygem: @existing_gem, created_at: 4.days.ago)

      @another_gem = create(:rubygem)
      @third = create(:version, rubygem: @another_gem, created_at: 3.days.ago)
      @first = create(:version, rubygem: @another_gem, created_at: 1.minute.ago)
      @yanked = create(:version, rubygem: @another_gem, created_at: 30.seconds.ago, indexed: false)

      @bad_gem = create(:rubygem)
      @only_one = create(:version, rubygem: @bad_gem, created_at: 1.minute.ago)
      create(:version, rubygem: @bad_gem, created_at: 2.minutes.ago, indexed: false)
    end

    should "order gems by created at and show only gems that have more than one version" do
      versions = Version.just_updated

      assert_equal 4, versions.size
      assert_equal [@first, @second, @third, @fourth], versions
    end

    should "include gems whose previous indexed version is older than 6 months" do
      older_gem = create(:rubygem)
      create(:version, rubygem: older_gem, created_at: 1.year.ago)
      recent_version = create(:version, rubygem: older_gem, created_at: 10.seconds.ago)

      versions = Version.just_updated

      assert_equal recent_version, versions.first
    end
  end

  context "with a rubygem" do
    setup do
      @rubygem = create(:rubygem)
    end

    should "not allow duplicate versions" do
      @version = build(:version, rubygem: @rubygem, number: "1.0.0", platform: "ruby")
      @dup_version = @version.dup
      @number_version = build(:version, rubygem: @rubygem, number: "2.0.0", platform: "ruby")
      @platform_version = build(:version, rubygem: @rubygem, number: "1.0.0", platform: "mswin32")

      assert @version.save
      assert @number_version.save
      assert @platform_version.save
      refute_predicate @dup_version, :valid?
    end

    should "record the Ruby ABI on the pushed version event" do
      version = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "x86_64-linux", gem_platform: "x86_64-linux",
                       required_ruby_version: "~> 3.4.0",
                       required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
                       ruby_abi: "3.4",
                       sha256: Digest::SHA2.base64digest("abi-event-1.0.0"))

      pushed = @rubygem.events.where(tag: Events::RubygemEvent::VERSION_PUSHED).sole

      assert_equal "3.4", pushed.additional.ruby_abi
      assert_equal version.sha256_hex, pushed.additional.sha256
    end

    should "not allow a ruby_abi that is not a Ruby minor version" do
      version = build(:version, rubygem: @rubygem, number: "1.0.0", platform: "x86_64-linux", gem_platform: "x86_64-linux",
                      required_ruby_version: "~> 3.4.0",
                      required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
                      ruby_abi: "banana",
                      sha256: Digest::SHA2.base64digest("abi-format-1.0.0"))

      refute_predicate version, :valid?
      assert_includes version.errors[:ruby_abi], "is invalid"
    end

    should "not allow a ruby_abi on an unplatformed version" do
      version = build(:version, rubygem: @rubygem, number: "1.0.0", platform: "ruby", gem_platform: "ruby",
                      required_ruby_version: "~> 3.4.0", ruby_abi: "3.4")

      refute_predicate version, :valid?
      assert_includes version.errors[:ruby_abi], "must be blank"
    end

    should "allow duplicate versions with different Ruby ABIs" do
      existing_version = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "arm64-darwin-25",
        required_ruby_version: "~> 3.3.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.3")

      version = build(:version, rubygem: @rubygem, number: existing_version.number, platform: existing_version.platform,
        gem_platform: existing_version.gem_platform, required_ruby_version: "~> 3.4.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.4")

      assert_predicate version, :valid?
    end

    should "not allow duplicate versions with the same Ruby ABI" do
      existing_version = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "arm64-darwin-25",
        required_ruby_version: "~> 3.3.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.3")

      version = build(:version, rubygem: @rubygem, number: existing_version.number, platform: existing_version.platform,
        gem_platform: existing_version.gem_platform, required_ruby_version: "~> 3.3.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.3")

      refute_predicate version, :valid?

      assert_raises ActiveRecord::RecordNotUnique do
        version.save!(validate: false)
      end
    end

    should "not allow duplicate versions with nil Ruby ABIs" do
      create(
        :version,
        rubygem: @rubygem,
        number: "1.0.0",
        platform: "arm64-darwin-25",
        gem_platform: "arm64-darwin-25",
        required_ruby_version: ">= 3.2"
      )

      duplicate = build(
        :version,
        rubygem: @rubygem,
        number: "1.0.0",
        platform: "arm64-darwin-25",
        gem_platform: "arm64-darwin-25",
        required_ruby_version: ">= 3.0"
      )

      refute_predicate duplicate, :valid?
      assert_nil duplicate.ruby_abi

      assert_raises ActiveRecord::RecordNotUnique do
        duplicate.save!(validate: false)
      end
    end

    should "allow canonical number duplicates with different Ruby ABIs" do
      existing_version = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "arm64-darwin-25",
        required_ruby_version: "~> 3.3.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.3")

      version = build(:version, rubygem: @rubygem, number: "1.0", platform: existing_version.platform,
        gem_platform: existing_version.gem_platform, required_ruby_version: "~> 3.4.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.4")

      assert_predicate version, :valid?
    end

    should "not allow canonical number duplicates with the same Ruby ABI" do
      existing_version = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "arm64-darwin-25",
        required_ruby_version: "~> 3.3.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.3")

      version = build(:version, rubygem: @rubygem, number: "1.0", platform: existing_version.platform,
        gem_platform: existing_version.gem_platform, required_ruby_version: "~> 3.3.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION, ruby_abi: "3.3")

      refute_predicate version, :valid?
    end

    should "be able to find dependencies" do
      @dependency = create(:rubygem)
      @version = build(:version, rubygem: @rubygem, number: "1.0.0", platform: "ruby")
      @version.dependencies << create(:dependency, version: @version, rubygem: @dependency)

      refute_empty Version.first.dependencies
    end

    should "sort dependencies alphabetically" do
      @version = build(:version, rubygem: @rubygem, number: "1.0.0", platform: "ruby")

      @first_dependency_by_alpha = create(:rubygem, name: "acts_as_indexed")
      @second_dependency_by_alpha = create(:rubygem, name: "friendly_id")
      @third_dependency_by_alpha = create(:rubygem, name: "refinerycms")

      @version.dependencies << create(:dependency,
        version: @version,
        rubygem: @second_dependency_by_alpha)
      @version.dependencies << create(:dependency,
        version: @version,
        rubygem: @third_dependency_by_alpha)
      @version.dependencies << create(:dependency,
        version: @version,
        rubygem: @first_dependency_by_alpha)

      assert_equal @first_dependency_by_alpha.name, @version.dependencies.first.name
      assert_equal @second_dependency_by_alpha.name, @version.dependencies[1].name
      assert_equal @third_dependency_by_alpha.name, @version.dependencies.last.name
    end
  end

  context "with a rubygems version" do
    setup do
      @required_rubygems_version = ">= 2.6.4"
      @version = build(:version)
    end

    context "#rely_on_built_at?" do
      setup do
        created_at = Date.parse("2009-07-25")
        built_at = created_at - 30.days
        @version.update(created_at: created_at, built_at: built_at)
      end

      should "return true created_at date is equal 2009-07-25 and built_at is present and not higher than created_at" do
        assert_predicate @version, :rely_on_built_at?
      end

      should "return false if built_at is not set" do
        @version.update(built_at: nil)

        refute_predicate @version, :rely_on_built_at?
      end

      should "return false if created_at is not 2009-07-25" do
        @version.update(created_at: Date.parse("2020-01-01"))

        refute_predicate @version, :rely_on_built_at?
      end

      should "return false if built_at is higher than 2009-07-25" do
        @version.update(built_at: Date.parse("2020-01-01"))

        refute_predicate @version, :rely_on_built_at?
      end
    end

    context "#authored_at" do
      setup do
        @built_at = Version::RUBYGEMS_IMPORT_DATE - 60.days
        @version.update(built_at: @built_at, created_at: Version::RUBYGEMS_IMPORT_DATE)
      end

      should "return built_at as if #rely_on_built_at? returns true" do
        assert_equal @built_at, @version.authored_at
      end

      should "return created_at if #rely_on_built_at? returns false" do
        created_at = Version::RUBYGEMS_IMPORT_DATE + 1.day
        @version.update(created_at: created_at)

        assert_equal created_at, @version.authored_at
      end
    end

    context ".oldest_authored_at scope" do
      setup do
        @built_at = Version::RUBYGEMS_IMPORT_DATE - 60.days
        @version.update(built_at: @built_at, created_at: Version::RUBYGEMS_IMPORT_DATE)
        _newer_version = create(:version, rubygem: @version.rubygem)
      end

      should "return the built_at of the oldest version when created_at is the same as RUBYGEMS_IMPORT_DATE" do
        assert_equal @built_at, Version.oldest_authored_at
      end

      should "return the created_at of the oldest version when created_at is not the same as RUBYGEMS_IMPORT_DATE" do
        created_at = Version::RUBYGEMS_IMPORT_DATE + 1.day
        @version.update(created_at: created_at)

        assert_equal created_at, Version.oldest_authored_at
      end
    end

    should "have a rubygems version" do
      @version.update(required_rubygems_version: @required_rubygems_version)
      new_version = Version.find(@version.id)

      assert_equal new_version.required_rubygems_version, @required_rubygems_version
    end

    should "limit the character length" do
      @version.required_rubygems_version = format(">=%s", "0" * 1024)
      @version.validate

      assert_equal(["is too long (maximum is 255 characters)", "must be list of valid requirements"],
                   @version.errors.messages[:required_rubygems_version])
    end
  end

  context "without a rubygems version" do
    setup do
      @version = build(:version)
    end

    should "allow empty value" do
      @version.required_rubygems_version = ""
      @version.validate

      assert_empty(@version.errors.messages[:required_rubygems_version])
    end

    should "not have a rubygems version" do
      @version.update(required_rubygems_version: nil)
      nil_version = Version.find(@version.id)

      assert_nil nil_version.required_rubygems_version
    end
  end

  context "with authors" do
    setup do
      @version = build(:version)
    end

    should "validate maxiumum author field length" do
      @version.authors = Array.new(6000) { "test author" }
      @version.validate

      assert_equal(["is too long (maximum is 64000 characters)"], @version.errors.messages[:authors])
    end
  end

  context "with a description" do
    setup do
      @version = build(:version)
    end

    should "validate description length" do
      @version.description = "test description" * 6000
      @version.validate

      assert_equal(["is too long (maximum is 64000 characters)"], @version.errors.messages[:description])
    end

    should "allow empty description" do
      @version.description = ""
      @version.validate

      assert_empty(@version.errors.messages[:description])
    end
  end

  context "with a summary" do
    setup do
      @version = build(:version)
    end

    should "validate summary length" do
      @version.summary = "test description" * 6000
      @version.validate

      assert_equal(["is too long (maximum is 64000 characters)"], @version.errors.messages[:summary])
    end

    should "allow empty summary" do
      @version.summary = ""
      @version.validate

      assert_empty(@version.errors.messages[:summary])
    end
  end

  context "with a ruby version" do
    setup do
      @required_ruby_version = ">= 1.9.3"
      @version = build(:version)
    end
    subject { @version }

    should "have a ruby version" do
      @version.required_ruby_version = @required_ruby_version
      @version.save!
      new_version = Version.find(@version.id)

      assert_equal new_version.required_ruby_version, @required_ruby_version
    end
  end

  context "without a ruby version" do
    setup do
      @version = build(:version)
    end
    subject { @version }

    should "not have a ruby version" do
      @version.required_ruby_version = nil
      @version.save!
      nil_version = Version.find(@version.id)

      assert_nil nil_version.required_ruby_version
    end
  end

  context "with canonical number" do
    setup { @rubygem = create(:rubygem, number: "1.0.0") }

    should "be invalid with trailing zero in segments" do
      version = build(:version, rubygem: @rubygem, number: "1.0.0.0")

      refute_predicate version, :valid?
      assert_equal(["has already been taken. Existing version: 1.0.0"], version.errors.messages[:canonical_number])
    end

    should "be invalid with fewer zero in segments" do
      version = build(:version, rubygem: @rubygem, number: "1.0")

      refute_predicate version, :valid?
      assert_equal(["has already been taken. Existing version: 1.0.0"], version.errors.messages[:canonical_number])
    end

    should "be invalid with leading zero in significant segments" do
      version = build(:version, rubygem: @rubygem, number: "01.0.0")

      refute_predicate version, :valid?
      assert_equal(["has already been taken. Existing version: 1.0.0"], version.errors.messages[:canonical_number])
    end

    should "be valid in a different platform" do
      version = build(:version, rubygem: @rubygem, number: "1.0.0", platform: "win32")

      assert_predicate version, :valid?
    end

    should "be valid with prerelease" do
      version = build(:version, rubygem: @rubygem, number: "1.0.0.pre")

      assert_predicate version, :valid?
    end
  end

  context "with a version" do
    setup do
      @version = build(:version)
      @info = "some info"
    end
    subject { @version }

    should allow_value("1.2.3.pre").for(:number)
    should_not allow_value("#YAML<CEREALIZATION-FAIL>").for(:number)
    should_not allow_value("1.2.3-\"[javalol]\"").for(:number)
    should_not allow_value("0.8.45::Gem::PLATFORM::FAILBOAT").for(:number)
    should_not allow_value("1.2.3\n<bad>").for(:number)
    should_not allow_value("1.2.3-bad").for(:number)
    should_not allow_value("1.2.3.").for(:number)
    should_not allow_value("1.2.3.gem").for(:number)

    should allow_value("ruby").for(:platform)
    should allow_value("mswin32").for(:platform)
    should allow_value("x86_64-linux").for(:platform)
    should allow_value("it.is.fine").for(:platform)
    should_not allow_value("Gem::Platform::Ruby").for(:platform)
    should_not allow_value("ruby.gem").for(:platform)

    should allow_value(nil).for(:status)
    should allow_value("pushing").for(:status)
    should allow_value("staged").for(:status)
    should allow_value("published").for(:status)
    should allow_value("yanked").for(:status)
    should_not allow_value("unknown").for(:status)

    should "be invalid with platform longer than maximum field length" do
      @version.platform = "r" * (Gemcutter::MAX_FIELD_LENGTH + 1)

      refute_predicate @version, :valid?
      assert_equal(["is too long (maximum is 255 characters)"], @version.errors.messages[:platform])
    end

    should "be invalid with number longer than maximum field length" do
      long_number_suffix = ".1" * (Gemcutter::MAX_FIELD_LENGTH + 1)
      @version.number = "1#{long_number_suffix}"

      refute_predicate @version, :valid?
      assert_equal(["is too long (maximum is 255 characters)"], @version.errors.messages[:number])
    end
    should "be invalid with licenses longer than maximum field length" do
      @version.licenses = "r" * (Gemcutter::MAX_FIELD_LENGTH + 1)

      refute_predicate @version, :valid?
      assert_equal(["is too long (maximum is 255 characters)"], @version.errors.messages[:licenses])
    end

    should "give number for #to_s" do
      assert_equal @version.number, @version.to_s
    end

    should "not be platformed" do
      refute_predicate @version, :platformed?
    end

    should "omit the ruby platform from staged route params" do
      assert_equal({ platform: nil, ruby_abi: nil }, @version.staged_route_params)
    end

    should "keep platform and ruby_abi in staged route params" do
      version = build(:version, platform: "x86_64-linux", gem_platform: "x86_64-linux", ruby_abi: "3.4")

      assert_equal({ platform: "x86_64-linux", ruby_abi: "3.4" }, version.staged_route_params)
    end

    should "save full name" do
      @version.save!

      assert_equal "#{@version.rubygem.name}-#{@version.number}", @version.full_name
      assert_equal @version.number, @version.slug
    end

    should "compose gem_file_name" do
      @version.full_name = "abc-1.1.1"

      assert_equal "abc-1.1.1.gem", @version.gem_file_name
    end

    context ".ruby_abi_for" do
      should "return the Ruby ABI when required_ruby_version targets a single Ruby minor version" do
        assert_equal "3.2", derived_abi("~> 3.2.0")
      end

      should "return nil for versions without a platform" do
        assert_nil derived_abi("~> 3.2.0", platform: "ruby")
        assert_nil derived_abi("~> 3.2.0", platform: nil)
      end

      should "return nil when required_ruby_version is broad" do
        assert_nil derived_abi(">= 3.2")
      end

      should "return nil for clean requirements with more than three segments" do
        assert_nil derived_abi("~> 3.2.0.0")
      end

      should "return nil when required_ruby_version has multiple requirements" do
        assert_nil derived_abi(">= 3.2, < 3.4")
      end

      should "return nil when required_ruby_version is malformed" do
        assert_nil derived_abi("not a requirement")
      end

      should "return nil when required_ruby_version indicates multiple Ruby ABIs" do
        assert_nil derived_abi("~> 3.2")
      end

      should "return nil when required_ruby_version is blank" do
        assert_nil derived_abi("")
      end

      should "return nil for patch-specific pessimistic requirements" do
        assert_nil derived_abi("~> 3.2.1")
      end
    end

    context "#content_addressify!" do
      should "store the content address for versions targeting a single Ruby ABI" do
        version = create(:version, rubygem: create(:rubygem, name: "addressed"), number: "1.0.0",
                         platform: "x86_64-linux", gem_platform: "x86_64-linux",
                         required_ruby_version: "~> 3.4.0",
                         required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
                         ruby_abi: "3.4",
                         sha256: Digest::SHA2.base64digest("addressed-1.0.0"))

        assert_equal version.sha256_hex.first(Version::DEFAULT_CONTENT_ADDRESS_LENGTH), version.content_address
      end

      should "not store a content address for versions supporting multiple Ruby ABIs" do
        version = create(:version, rubygem: create(:rubygem, name: "plain"), number: "1.0.0",
                         platform: "x86_64-linux", gem_platform: "x86_64-linux",
                         required_ruby_version: ">= 3.2")

        assert_nil version.content_address
      end

      should "not store a content address for unplatformed versions" do
        version = create(:version, rubygem: create(:rubygem, name: "unplat"), number: "20260101",
                         platform: "ruby", gem_platform: "ruby",
                         required_ruby_version: "~> 3.2.0")

        assert_nil version.content_address
      end

      should "not attempt to derive a content address without a rubygem" do
        version = Version.new(number: "1.0.0", platform: "x86_64-linux", gem_platform: "x86_64-linux",
                              ruby_abi: "3.4", sha256: Digest::SHA2.base64digest("orphan-1.0.0"))

        refute_predicate version, :valid?
        assert_nil version.content_address
      end

      should "be invalid when a platformed version with no ruby_abi has a content address" do
        version = build(:version, rubygem: create(:rubygem, name: "inconsistent"), number: "1.0.0",
                        platform: "x86_64-linux", gem_platform: "x86_64-linux",
                        ruby_abi: nil, content_address: "abcdef12")

        refute_predicate version, :valid?
        assert_includes version.errors[:content_address], "must be blank"
      end

      should "reject content addresses that do not match the address format" do
        version = build(:version, rubygem: create(:rubygem, name: "badaddr"), number: "1.0.0",
                        platform: "x86_64-linux", gem_platform: "x86_64-linux",
                        required_ruby_version: "~> 3.4.0",
                        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
                        ruby_abi: "3.4",
                        sha256: Digest::SHA2.base64digest("badaddr-1.0.0"))
        version.content_address = "not hex!"

        refute_predicate version, :valid?
        assert_includes version.errors[:content_address], "is invalid"
      end
    end

    context "#manifest" do
      setup do
        @rubygem = create(:rubygem, name: "manifest-iso")
        @skinny32 = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "x86_64-linux", gem_platform: "x86_64-linux",
                            required_ruby_version: "~> 3.2.0", required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
                            ruby_abi: "3.2",
                            sha256: Digest::SHA2.base64digest("manifest-iso-1.0.0-x86_64-linux-3.2"))
        @skinny34 = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "x86_64-linux", gem_platform: "x86_64-linux",
                            required_ruby_version: "~> 3.4.0", required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
                            ruby_abi: "3.4",
                            sha256: Digest::SHA2.base64digest("manifest-iso-1.0.0-x86_64-linux-3.4"))
      end

      should "key the manifest by the content address, not the platform" do
        assert_equal "1.0.0-#{@skinny32.content_address}", @skinny32.manifest.version
        assert_equal "1.0.0-#{@skinny34.content_address}", @skinny34.manifest.version
        refute_equal @skinny32.manifest.version, @skinny34.manifest.version
      end

      should "give each ABI variant an isolated checksums namespace" do
        @skinny32.manifest.store_checksums("lib/a.rb" => "aaa11111")
        @skinny34.manifest.store_checksums("lib/a.rb" => "bbb22222")

        assert_equal "aaa11111", @skinny32.manifest.checksums["lib/a.rb"]
        assert_equal "bbb22222", @skinny34.manifest.checksums["lib/a.rb"]
      end

      should "yank one ABI variant without removing the other's checksums" do
        @skinny32.manifest.store_checksums("lib/a.rb" => "aaa11111")
        @skinny34.manifest.store_checksums("lib/a.rb" => "bbb22222")

        @skinny32.manifest.yank

        assert_empty @skinny32.manifest.checksums
        assert_equal "bbb22222", @skinny34.manifest.checksums["lib/a.rb"]
      end

      should "use the platform-keyed manifest for non-content-addressable versions" do
        fat = create(:version, rubygem: @rubygem, number: "1.0.0", platform: "x86_64-linux", gem_platform: "x86_64-linux")

        assert_equal "1.0.0-x86_64-linux", fat.manifest.version
      end
    end

    should "raise an ActiveRecord::RecordNotFound if an invalid slug is given" do
      assert_raise ActiveRecord::RecordNotFound do
        @version.rubygem.find_version!(number: "some stupid version 399", platform: @version.platform)
      end
    end

    should "raise an ActiveRecord::RecordNotFound if the full name belongs to a different gem" do
      prefix = create(:version, rubygem: build(:rubygem, name: "foo"), number: "0.1.0", platform: "ruby")
      create(:version, rubygem: build(:rubygem, name: "foo-bar"), number: "0.1.0", platform: "ruby")
      assert_raise ActiveRecord::RecordNotFound do
        prefix.rubygem.find_version!(number: "bar-0.1.0", platform: prefix.platform)
      end
    end

    context "with content-addressable naming" do
      setup do
        @rubygem = create(:rubygem, name: "nokogiri")
      end

      should "use platform identity for versions targeting multiple Ruby ABIs" do
        version = create(
          :version,
          rubygem: @rubygem,
          number: "1.18.9",
          platform: "arm64-darwin-25",
          gem_platform: "arm64-darwin-25",
          required_ruby_version: ">= 3.2"
        )

        assert_equal("nokogiri-1.18.9-arm64-darwin-25", version.full_name)
        assert_equal("nokogiri-1.18.9-arm64-darwin-25", version.gem_full_name)
        assert_equal("#{version.full_name}.gem", version.gem_file_name)
      end

      should "use sha256 identity for versions targeting a single Ruby ABI" do
        version = build(
          :version,
          rubygem: @rubygem,
          number: "1.18.9",
          platform: "arm64-darwin-25",
          gem_platform: "arm64-darwin-25",
          required_ruby_version: "~> 3.4.0",
          required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
          ruby_abi: "3.4",
          sha256: Digest::SHA2.base64digest("content addressable gem")
        )

        version.save!

        expected_identity = "nokogiri-1.18.9-#{version.sha256_hex.first(8)}"

        assert_equal(expected_identity, version.full_name)
        assert_equal(expected_identity, version.gem_full_name)
        assert_equal("#{version.full_name}.gem", version.gem_file_name)
      end

      should "extend sha256 identity when another version already uses the first eight characters" do
        shared_hex_prefix = "abc12345"
        existing_sha256 = encoded_sha256_with_hex_prefix(shared_hex_prefix + ("0" * 56))
        colliding_sha256 = encoded_sha256_with_hex_prefix(shared_hex_prefix + ("1" * 56))

        existing_version = build(
          :version,
          rubygem: @rubygem,
          number: "1.18.9",
          platform: "arm64-darwin-25",
          gem_platform: "arm64-darwin-25",
          required_ruby_version: "~> 3.3.0",
          required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
          sha256: existing_sha256,
          ruby_abi: "3.3"
        )
        existing_version.save!

        version = build(
          :version,
          rubygem: @rubygem,
          number: "1.18.9",
          platform: "x86_64-darwin-25",
          gem_platform: "x86_64-darwin-25",
          required_ruby_version: "~> 3.4.0",
          required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
          sha256: colliding_sha256,
          ruby_abi: "3.4"
        )
        version.save!

        expected_identity = "nokogiri-1.18.9-#{version.sha256_hex.first(9)}"

        assert_equal(expected_identity, version.full_name)
        assert_equal(expected_identity, version.gem_full_name)
        refute_equal(existing_version.full_name, version.full_name)
        assert_includes version.reload.to_title, "1.18.9-#{version.sha256_hex.first(9)}"
      end

      should "derive the content address from full_name without a uniqueness query once computed" do
        version = create(
          :version,
          rubygem: @rubygem,
          number: "1.18.9",
          platform: "arm64-darwin-25",
          gem_platform: "arm64-darwin-25",
          required_ruby_version: "~> 3.4.0",
          required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
          ruby_abi: "3.4",
          sha256: Digest::SHA2.base64digest("content addressable gem")
        )
        version.reload

        Version.expects(:where).never

        assert_includes version.to_title, "1.18.9-#{version.sha256_hex.first(8)}"
      end

      should "be invalid when content-addressable version has no sha256" do
        version = build(
          :version,
          rubygem: @rubygem,
          number: "1.18.9",
          platform: "x86_64-darwin-25",
          gem_platform: "x86_64-darwin-25",
          required_ruby_version: "~> 3.4.0",
          required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
          sha256: nil,
          ruby_abi: "3.4"
        )

        refute_predicate version, :valid?
        assert_includes version.errors[:sha256], "can't be blank"
      end
    end

    context "content-addressable required_rubygems_version floor validation" do
      setup do
        @rubygem = create(:rubygem, name: "sandworm")
        @content_addressable_version = build(
          :version,
          rubygem: @rubygem,
          number: "1.0.0",
          platform: "arm64-darwin-25",
          gem_platform: "arm64-darwin-25",
          required_ruby_version: "~> 3.4.0",
          required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
          ruby_abi: "3.4",
          sha256: Digest::SHA2.base64digest("sandworm-1.0.0-arm64-darwin-25-3.4")
        )
      end

      should "be valid when required rubygems version meets the floor" do
        assert_predicate @content_addressable_version, :valid?
      end

      should "be invalid when required rubygems version is below the floor" do
        @content_addressable_version.required_rubygems_version = ">= 0"

        refute_predicate @content_addressable_version, :valid?
        assert_includes @content_addressable_version.errors[:required_rubygems_version],
                        "must be #{Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION} " \
                        "for content-addressable gems (set required_rubygems_version in the gemspec)"
      end

      should "be invalid when required rubygems version is blank" do
        @content_addressable_version.required_rubygems_version = nil

        refute_predicate @content_addressable_version, :valid?
      end

      should "be invalid when only an upper bound is present" do
        @content_addressable_version.required_rubygems_version = "< 5"

        refute_predicate @content_addressable_version, :valid?
      end

      should "be invalid when lower bound is below the floor even with an upper bound" do
        @content_addressable_version.required_rubygems_version = ">= 3.0, < 5"

        refute_predicate @content_addressable_version, :valid?
      end

      should "be valid when required rubygems version is higher than the floor" do
        @content_addressable_version.required_rubygems_version = ">= 5.0.0"

        assert_predicate @content_addressable_version, :valid?
      end

      should "be valid when compound requirement lower bound satisfies the floor" do
        @content_addressable_version.required_rubygems_version = ">= 4.2, < 5"

        assert_predicate @content_addressable_version, :valid?
      end

      should "be valid when = operator value satisfies the floor" do
        @content_addressable_version.required_rubygems_version = "= 4.2"

        assert_predicate @content_addressable_version, :valid?
      end

      should "be valid when ~> operator lower bound satisfies the floor" do
        @content_addressable_version.required_rubygems_version = "~> 4.2"

        assert_predicate @content_addressable_version, :valid?
      end

      should "be invalid when ~> operator lower bound is below the floor" do
        @content_addressable_version.required_rubygems_version = "~> 4.0"

        refute_predicate @content_addressable_version, :valid?
      end

      should "not validate required rubygems version floor for non-content-addressable gems" do
        version = build(:version, rubygem: @rubygem, number: "2.0.0", required_rubygems_version: ">= 3.0", ruby_abi: nil)

        assert_predicate version, :valid?
      end
    end

    %w[x86_64-linux java mswin x86-mswin32-60].each do |platform|
      should "be able to find with platform of #{platform}" do
        version = create(:version, platform: platform)
        slug = "#{version.number}-#{platform}"

        assert_predicate version, :platformed?
        assert_equal version.reload, version.rubygem.find_version!(number: version.number, platform: platform)
        assert_equal slug, version.slug
      end
    end

    should "have a default download count" do
      assert_predicate @version.downloads_count, :zero?
    end

    should "give no version flag for the latest version" do
      new_version = create(:version, rubygem: @version.rubygem, built_at: 1.day.from_now)

      assert_equal "gem install #{@version.rubygem.name} -v #{@version.number}", @version.to_install
      assert_equal "gem install #{new_version.rubygem.name}", new_version.to_install
    end

    should "tack on prerelease flag" do
      @version.update(number: "0.3.0.pre")
      new_version = create(:version,
        rubygem: @version.rubygem,
        built_at: 1.day.from_now,
        number: "0.4.0.pre")

      assert @version.prerelease
      assert @version.read_attribute(:prerelease) # This checks to see if the callback worked
      assert new_version.prerelease

      @version.rubygem.reorder_versions

      assert_equal "gem install #{@version.rubygem.name} -v #{@version.number} --pre",
        @version.to_install
      assert_equal "gem install #{new_version.rubygem.name} --pre",
        new_version.to_install
    end

    should "give no version count for the latest prerelease version" do
      @version.update(number: "0.3.0.pre")
      old_version = create(:version,
        rubygem: @version.rubygem,
        built_at: 1.day.from_now,
        number: "0.2.0")

      assert @version.prerelease
      refute old_version.prerelease

      @version.rubygem.reorder_versions

      assert_equal "gem install #{@version.rubygem.name} --pre", @version.to_install
      assert_equal "gem install #{old_version.rubygem.name}", old_version.to_install
    end

    should "give title for #to_title" do
      assert_equal "#{@version.rubygem.name} (#{@version})", @version.to_title
    end

    context "#to_bundler" do
      should "give feature release version and bugfix up to current version for patched versions" do
        patched_version = build(:version, number: "1.0.3")
        name = patched_version.rubygem.name
        actual = patched_version.to_bundler
        expected = %(gem '#{name}', '>= 1.0.3')

        assert_equal expected, actual
      end

      should "give only feature release version if no bug fix" do
        no_bugfix = build(:version, number: "1.0")
        name = no_bugfix.rubygem.name
        actual = no_bugfix.to_bundler
        expected = %(gem '#{name}', '>= 1.0')

        assert_equal expected, actual
      end

      should "give only feature release version if long version specified with no bugfix" do
        long_version = build(:version, number: "1.0.0.0")
        name = long_version.rubygem.name
        actual = long_version.to_bundler
        expected = %(gem '#{name}', '>= 1.0')

        assert_equal expected, actual
      end

      should "give feature release version up to current version if long version specified with bugfix" do
        long_version = build(:version, number: "1.0.3.0")
        name = long_version.rubygem.name
        actual = long_version.to_bundler
        expected = %(gem '#{name}', '>= 1.0.3.0')

        assert_equal expected, actual
      end

      should "give bugfix version if < 1.0.0" do
        early_version = build(:version, number: "0.1.2")
        name = early_version.rubygem.name
        actual = early_version.to_bundler
        expected = %(gem '#{name}', '>= 0.1.2')

        assert_equal expected, actual
      end

      should "not include major version of gem for pre releases" do
        prerelease_version = create(:version, number: "4.0.0.pre")
        name = prerelease_version.rubygem.name
        actual = prerelease_version.to_bundler
        expected = %(gem '#{name}', '>= 4.0.0.pre')

        assert_equal expected, actual
      end
    end

    should "give title and platform for #to_title" do
      @version.platform = "zomg"

      assert_equal "#{@version.rubygem.name} (#{@version.number}-zomg)", @version.to_title
    end

    should "give content address, platform and Ruby ABI for #to_title" do
      rubygem = create(:rubygem, name: "nokogiri")
      version = create(
        :version,
        rubygem: rubygem,
        number: "1.18.9",
        platform: "arm64-darwin-25",
        gem_platform: "arm64-darwin-25",
        required_ruby_version: "~> 3.4.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
        ruby_abi: "3.4",
        sha256: Digest::SHA2.base64digest("content addressable gem")
      )
      expected_content_address = version.sha256_hex.first(Version::DEFAULT_CONTENT_ADDRESS_LENGTH).to_s

      assert_equal "nokogiri (1.18.9-#{expected_content_address}, Platform: arm64-darwin-25, Ruby ABI 3.4)", version.to_title
    end

    should "have description for info" do
      @version.description = @info

      assert_equal @info, @version.info
    end

    should "have summary for info if description does not exist" do
      @version.description = nil
      @version.summary = @info

      assert_equal @info, @version.info
    end

    should "have summary for info if description is blank" do
      @version.description = ""
      @version.summary = @info

      assert_equal @info, @version.info
    end

    should "have some text for info if neither summary or description exist" do
      @version.description = nil
      @version.summary = nil

      assert_equal "This rubygem does not have a description or summary.", @version.info
    end

    should "give 'N/A' for size when size not available" do
      @version.size = nil

      assert_equal "N/A", @version.size
    end
  end

  context "with a very long authors string" do
    should "create without error" do
      version =
        create(:version,
          authors: [
            "Fbdoorman: David Pelaez",
            "MiniFB:Appoxy",
            "Dan Croak",
            "Mike Burns",
            "Jason Morrison",
            "Joe Ferris",
            "Eugene Bolshakov",
            "Nick Quaranto",
            "Josh Nichols",
            "Mike Breen",
            "Marcel G\303\266rner",
            "Bence Nagy",
            "Ben Mabey",
            "Eloy Duran",
            "Tim Pope",
            "Mihai Anca",
            "Mark Cornick",
            "Shay Arnett",
            "Jon Yurek",
            "Chad Pytel"
          ])

      assert_predicate version, :persisted?
    end
  end

  context "when indexing" do
    setup do
      @rubygem = build(:rubygem)
      @first_version = build(:version, rubygem: @rubygem, number: "0.0.1", built_at: 7.days.ago)
      @second_version = build(:version, rubygem: @rubygem, number: "0.0.2", built_at: 6.days.ago)
      @third_version  = build(:version, rubygem: @rubygem, number: "0.0.3", built_at: 5.days.ago)
      @fourth_version = build(:version, rubygem: @rubygem, number: "0.0.4", built_at: 5.days.ago)
    end

    should "always sort properly" do
      assert_equal(-1, @first_version <=> @second_version)
      assert_equal(-1, @first_version <=> @third_version)
      assert_equal(-1, @first_version <=> @fourth_version)

      assert_equal(1,  @second_version <=> @first_version)
      assert_equal(-1, @second_version <=> @third_version)
      assert_equal(-1, @second_version <=> @fourth_version)

      assert_equal(1,  @third_version <=> @first_version)
      assert_equal(1,  @third_version <=> @second_version)
      assert_equal(-1, @third_version <=> @fourth_version)

      assert_equal(1, @fourth_version <=> @first_version)
      assert_equal(1, @fourth_version <=> @second_version)
      assert_equal(1, @fourth_version <=> @third_version)
    end
  end

  context "with mixed release and prerelease versions" do
    setup do
      @prerelease = build(:version, number: "1.0.rc1")
      @release    = build(:version, number: "1.0")
    end

    should "know if it is a prelease version" do
      assert_predicate @prerelease, :prerelease?
      refute_predicate @release, :prerelease?
    end

    should "return prerelease gems from the prerelease named scope" do
      [@prerelease, @release].each(&:save!)

      assert_equal [@prerelease], Version.prerelease
      assert_equal [@release],    Version.release
    end
  end

  context "with only prerelease versions" do
    setup do
      @rubygem = create(:rubygem)
      @one = create(:version, rubygem: @rubygem, number: "1.0.0.pre")
      @two = create(:version, rubygem: @rubygem, number: "1.0.1.pre")
      @three = create(:version, rubygem: @rubygem, number: "1.0.2.pre")
      @rubygem.reload
    end

    should "show last pushed as latest version" do
      assert_equal @three, @rubygem.most_recent_version
    end
  end

  context "with versions created out of order" do
    setup do
      @gem = create(:rubygem)
      create(:version, rubygem: @gem, number: "0.5")
      create(:version, rubygem: @gem, number: "0.3")
      @version_one_latest = create(:version, rubygem: @gem, number: "0.7")
      @version_one_earlier = create(:version, rubygem: @gem, number: "0.2")
      @gem.reload # make sure to reload the versions just created
    end

    should "be in the proper order" do
      assert_equal %w[0.7 0.5 0.3 0.2], @gem.versions.by_position.map(&:number)
    end

    should "know its latest version" do
      assert_equal "0.7", @gem.most_recent_version.number
    end

    context "with multiple rubygems and versions created out of order" do
      setup do
        @gem_two = create(:rubygem)
        @version_two_latest = create(:version, rubygem: @gem_two, number: "1.0")
        @version_two_earlier = create(:version, rubygem: @gem_two, number: "0.5")
      end

      should "be able to fetch the latest versions" do
        assert_contains Version.latest.map(&:id), @version_one_latest.id
        assert_contains Version.latest.map(&:id), @version_two_latest.id

        assert_does_not_contain Version.latest.map(&:id), @version_one_earlier.id
        assert_does_not_contain Version.latest.map(&:id), @version_two_earlier.id
      end
    end
  end

  context ".by_display_order" do
    setup do
      @rubygem = create(:rubygem, name: "display-order-test")
      @newest = create_content_addressable_version(@rubygem, number: "0.2.0", platform: "arm64-darwin", ruby_abi: "4.0")
      @source = create(:version, rubygem: @rubygem, number: "0.1.0")
      @multi_abi = create(:version, rubygem: @rubygem, number: "0.1.0", platform: "arm64-darwin", gem_platform: "arm64-darwin")
      @arm64_abi_four = create_content_addressable_version(@rubygem, number: "0.1.0", platform: "arm64-darwin", ruby_abi: "4.0")
      @arm64_abi_three = create_content_addressable_version(@rubygem, number: "0.1.0", platform: "arm64-darwin", ruby_abi: "3.3")
      @x86_abi_three = create_content_addressable_version(@rubygem, number: "0.1.0", platform: "x86_64-linux", ruby_abi: "3.3")
    end

    should "return versions in display order" do
      assert_equal [@newest, @source, @multi_abi, @arm64_abi_four, @arm64_abi_three, @x86_abi_three], @rubygem.versions.by_display_order.to_a
    end

    should "return previous and next versions in display order" do
      assert_equal [@source, nil], @newest.previous_and_next_in_display_order
      assert_equal [@arm64_abi_four, @source], @multi_abi.previous_and_next_in_display_order
      assert_equal [nil, @arm64_abi_three], @x86_abi_three.previous_and_next_in_display_order
    end

    should "return previous and next versions across position gaps, stale positions, nil positions, and deleted records" do
      gem = create(:rubygem, name: "display-order-edge-cases")
      oldest = create(:version, rubygem: gem, number: "0.1.0")
      middle = create(:version, rubygem: gem, number: "0.2.0")
      newest = create(:version, rubygem: gem, number: "0.3.0")

      assert_equal [oldest, newest], middle.previous_and_next_in_display_order

      newest.update_columns(position: 0)
      middle.update_columns(position: 5)
      oldest.update_columns(position: 10)

      assert_equal [oldest, newest], middle.previous_and_next_in_display_order
      assert_equal [middle, nil], newest.previous_and_next_in_display_order
      assert_equal [nil, middle], oldest.previous_and_next_in_display_order

      nil_newer = create(:version, rubygem: gem, number: "0.0.2")
      nil_older = create(:version, rubygem: gem, number: "0.0.1")
      newest.update_columns(position: 0)
      middle.update_columns(position: 5)
      oldest.update_columns(position: 10)
      nil_newer.update_columns(position: nil, created_at: 1.minute.ago)
      nil_older.update_columns(position: nil, created_at: 2.minutes.ago)

      assert_equal [nil_newer, middle], oldest.previous_and_next_in_display_order
      assert_equal [nil_older, oldest], nil_newer.previous_and_next_in_display_order
      assert_equal [nil, nil_newer], nil_older.previous_and_next_in_display_order

      single_gem = create(:rubygem, name: "display-order-single")
      only_version = create(:version, rubygem: single_gem, number: "1.0.0")

      assert_equal [nil, nil], only_version.previous_and_next_in_display_order
      assert_equal [nil, nil], build(:version, rubygem: single_gem).previous_and_next_in_display_order

      only_version.delete

      assert_equal [nil, nil], only_version.previous_and_next_in_display_order
    end

    should "find previous and next versions without sorting all versions of the gem" do
      gem = create(:rubygem, name: "display-order-bounded")
      versions = (1..10).map { |minor| create(:version, rubygem: gem, number: "1.#{minor}.0") }
      middle = versions[4].reload

      queries = []
      capture_sql = lambda do |*, payload|
        next if payload[:name] == "SCHEMA" || payload[:cached]
        next if payload[:sql].start_with?("BEGIN", "COMMIT", "ROLLBACK", "SAVEPOINT", "RELEASE", "EXPLAIN")

        queries << payload[:sql]
      end
      previous_version, next_version = ActiveSupport::Notifications.subscribed(capture_sql, "sql.active_record") do
        middle.previous_and_next_in_display_order
      end

      assert_equal [versions[3], versions[5]], [previous_version, next_version]
      assert_equal 1, queries.size

      plan = JSON.parse(ActiveRecord::Base.connection.select_value("EXPLAIN (ANALYZE, FORMAT JSON) #{queries.first}"))

      assert_equal 3, plan.first.dig("Plan", "Actual Rows").to_i
    end
  end

  context "with a few versions" do
    setup do
      @thin = create(:version, authors: %w[thin], built_at: 1.year.ago)
      @rake = create(:version, authors: %w[rake], built_at: 1.month.ago)
      @json = create(:version, authors: %w[json], built_at: 1.week.ago)
      @thor = create(:version, authors: %w[thor], built_at: 2.days.ago)
      @rack = create(:version, authors: %w[rack], built_at: 1.day.ago)
      @haml = create(:version, authors: %w[haml], built_at: 1.hour.ago)
      @dust = create(:version, authors: %w[dust], built_at: 1.day.from_now)
      @fake = create(:version, authors: %w[fake], indexed: false, built_at: 1.minute.ago)
    end

    should "get the latest versions" do
      assert_equal [@dust, @haml, @rack, @thor, @json].map(&:authors),
        Version.published.limit(5).map(&:authors)
      assert_equal [@dust, @haml, @rack, @thor, @json, @rake].map(&:authors),
        Version.published.limit(6).map(&:authors)
    end
  end

  context "with a few versions some owned by a user" do
    setup do
      @user      = create(:user)
      @gem       = create(:rubygem)
      @owned_one = create(:version, rubygem: @gem, built_at: 1.day.ago)
      @owned_two = create(:version, rubygem: @gem, built_at: 2.days.ago)
      @unowned   = create(:version)

      create(:ownership, rubygem: @gem, user: @user)
    end

    should "return the owned gems from #owned_by" do
      assert_contains Version.owned_by(@user).map(&:id), @owned_one.id
      assert_contains Version.owned_by(@user).map(&:id), @owned_two.id
    end

    should "not return the unowned versions from #owned_by" do
      assert_does_not_contain Version.owned_by(@user).map(&:id), @unowned.id
    end
  end

  context "with a few versions some subscribed to by a user" do
    setup do
      @user           = create(:user)
      @gem            = create(:rubygem)
      @subscribed_one = create(:version, rubygem: @gem)
      @subscribed_two = create(:version, rubygem: @gem)
      @unsubscribed   = create(:version)

      create(:subscription, rubygem: @gem, user: @user)
    end

    should "return the owned gems from #owned_by" do
      assert_contains Version.subscribed_to_by(@user).map(&:id), @subscribed_one.id
      assert_contains Version.subscribed_to_by(@user).map(&:id), @subscribed_two.id
    end

    should "not return the unowned versions from #owned_by" do
      assert_does_not_contain Version.subscribed_to_by(@user).map(&:id), @unsubscribed.id
    end

    should "order them from latest-oldest pushed to Gemcutter, not build data" do
      # Setup so that gem one was built earlier than gem two, but pushed to
      # Gemcutter after gem two
      # We do this so that:
      #  a) people with RSS will get smooth results, rather than gem versions
      #     jumping around the place
      #  b) people can't hijack the latest gem spot by building in the far
      #     future, but pushing today
      @subscribed_one.update(built_at: 3.days.ago,
                             created_at: 1.day.ago)
      @subscribed_two.update(built_at: 2.days.ago,
                             created_at: 2.days.ago)

      # Even though gem two was build before gem one, it was pushed to gemcutter first
      # Thus, we should have from newest to oldest, gem one, then gem two
      expected = [@subscribed_one, @subscribed_two].map do |s|
        s.created_at.to_fs(:db)
      end
      actual = Version.subscribed_to_by(@user).map do |s|
        s.created_at.to_fs(:db)
      end

      assert_equal expected, actual
    end
  end

  context "with a Gem::Specification" do
    setup do
      @spec = new_gemspec "test", "1.0.0", "a test gem", "ruby",
        ruby_version: ">= 1.8.7", rubygems_version: ">= 1.3"
      @version = build(:version)
    end

    [/foo/, 1337, foo: "bar"].each do |example|
      should "be invalid with authors as an Array of #{example.class}'s" do
        assert_raise ActiveRecord::RecordInvalid do
          @spec.authors = [example]
          @version.update_attributes_from_gem_specification!(@spec)
        end
      end
    end

    should "have attributes set properly from the specification" do
      @version.update_attributes_from_gem_specification!(@spec)

      assert @version.rubygem.indexed
      assert @version.indexed
      assert_equal @spec.authors.join(", "),              @version.authors
      assert_equal @spec.description,                     @version.description
      assert_equal @spec.summary,                         @version.summary
      assert_equal @spec.date,                            @version.built_at
      assert_equal @spec.metadata,                        @version.metadata
      assert_equal @spec.required_ruby_version.to_s,      @version.required_ruby_version
      assert_equal @spec.required_rubygems_version.to_s,  @version.required_rubygems_version
    end

    context "with metadata" do
      should "be invalid with empty string as link" do
        @version.metadata = { "source_code_uri" => "" }
        @version.validate

        assert_equal(["['source_code_uri'] does not appear to be a valid URL"], @version.errors.messages[:metadata])
      end

      should "be invalid with invalid link" do
        @version.metadata = { "source_code_uri" => "http:/github.com/bestgemever" }
        @version.validate

        assert_equal(["['source_code_uri'] does not appear to be a valid URL"], @version.errors.messages[:metadata])
      end

      should "be valid with valid link" do
        @version.metadata = { "source_code_uri" => "http://github.com/bestgemever" }

        assert @version.validate
        assert_empty(@version.errors.messages[:metadata])
      end

      should "be invalid with value larger than 1024 bytes" do
        large_value = "v" * 1025
        @version.metadata = { "key" => large_value }
        @version.validate

        assert_equal @version.errors.messages[:metadata], ["metadata value ['#{large_value}'] is too large (maximum is 1024 bytes)"]
      end

      should "be invalid with key larger than 251 bytes" do
        large_key = "h" * 129
        @version.metadata = { large_key => "value" }
        @version.validate

        assert_equal @version.errors.messages[:metadata], ["metadata key ['#{large_key}'] is too large (maximum is 128 bytes)"]
      end

      should "be invalid with empty key" do
        @version.metadata = { "" => "value" }
        @version.validate

        assert_equal(["metadata key is empty"], @version.errors.messages[:metadata])
      end
    end
  end

  context "indexes" do
    setup do
      @first_rubygem  = create(:rubygem, name: "first")
      @second_rubygem = create(:rubygem, name: "second")

      @first_version  = create(:version,
        rubygem: @first_rubygem,
        number: "0.0.1",
        platform: "ruby")
      @second_version = create(:version,
        rubygem: @first_rubygem,
        number: "0.0.2",
        platform: "ruby")
      @other_version = create(:version,
        rubygem: @second_rubygem,
        number: "0.0.2",
        platform: "java")
      @pre_version = create(:version,
        rubygem: @second_rubygem,
        number: "0.0.2.pre",
        platform: "java",
        prerelease: true)
      @content_addressable_version = create(:version,
        rubygem: @second_rubygem,
        number: "0.0.2",
        platform: "x86_64-linux-musl",
        gem_platform: "x86_64-linux-musl",
        required_ruby_version: "~> 3.4.0",
        required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
        ruby_abi: "3.4",
        sha256: Digest::SHA2.base64digest("second-0.0.2-x86_64-linux-musl"))
    end

    should "select only name, version, and platform for all gems" do
      assert_equal [
        ["first",  "0.0.1", "ruby"],
        ["first",  "0.0.2", "ruby"],
        ["second", "0.0.2", "java"]
      ], Version.rows_for_index
    end

    should "select only name, version, and platform for recent gems" do
      assert_equal [
        ["first",  "0.0.2", "ruby"],
        ["second", "0.0.2", "java"]
      ], Version.rows_for_latest_index
    end

    should "select only name, version, and platform for prerelease gems" do
      assert_equal [
        ["second", "0.0.2.pre", "java"]
      ], Version.rows_for_prerelease_index
    end
  end

  should "validate authors the same twice" do
    g = Rubygem.new(name: "test-gem")
    v = Version.new(authors: %w[arthurnn dwradcliffe], number: 1, platform: "ruby", gem_platform: "ruby", rubygem: g)

    assert_equal "arthurnn, dwradcliffe", v.authors
    assert_predicate v, :valid?
    assert_equal "arthurnn, dwradcliffe", v.authors
    assert_predicate v, :valid?
  end

  should "not allow full name collision" do
    g1 = Rubygem.create(name: "test-gem-733.t")
    Version.create(authors: %w[arthurnn dwradcliffe], number: "0.0.1", platform: "ruby", gem_platform: "ruby", rubygem: g1)
    g2 = Rubygem.create(name: "test-gem")
    v2 = Version.new(authors: %w[arthurnn dwradcliffe], number: "733.t-0.0.1", platform: "ruby", gem_platform: "ruby", rubygem: g2)

    refute_predicate v2, :valid?
    assert_equal %i[full_name gem_full_name number], v2.errors.attribute_names
  end

  context "checksums" do
    setup do
      @version = build(:version)
    end

    should "convert to hex on sha256_hex" do
      assert_equal "b5d4045c3f466fa91fe2cc6abe79232a1a57cdf104f7a26e716e0a1e2789df78",
        @version.sha256_hex
    end

    should "should return nil on sha256_hex when sha not avaible" do
      @version.sha256 = nil

      assert_nil @version.sha256_hex
    end
  end

  context "with cert_chain" do
    setup do
      cert_chain = File.read(File.expand_path("../certs/chain.pem", __dir__))
      @version = build(:version, cert_chain: CertificateChainSerializer.load(cert_chain))
    end

    should "return latest not before time" do
      latest_not_before = Time.new(2020, 4, 17).utc
      @version.cert_chain.first.not_before = latest_not_before
      @version.cert_chain.last.not_before = Time.new(2000, 4, 17).utc

      assert_equal latest_not_before, @version.cert_chain_valid_not_before
    end

    should "return earliest not after time" do
      earliest_not_after = Time.new(2022, 4, 17).utc
      @version.cert_chain.first.not_after = Time.new(2100, 4, 17).utc
      @version.cert_chain.last.not_after = earliest_not_after

      assert_equal earliest_not_after, @version.cert_chain_valid_not_after
    end

    should "return true if signature is expired" do
      @version.cert_chain.last.not_after = 1.year.ago

      assert_predicate @version, :signature_expired?
    end

    should "return false if signature is not expired" do
      @version.cert_chain.last.not_after = 1.year.from_now
      @version.cert_chain.first.not_after = 1.year.from_now

      refute_predicate @version, :signature_expired?
    end
  end

  context "created_between" do
    setup do
      @version = build(:version)
      @start_time = Time.zone.parse("2017-10-10")
      @end_time = Time.zone.parse("2017-11-10")
    end

    should "return versions created in the given range ordered by date and id" do
      created_at = Time.zone.parse("2017-10-20")
      other_version = create(:version, created_at: created_at)
      @version.created_at = created_at
      @version.save!

      assert_equal [other_version.id, @version.id], Version.created_between(@start_time, @end_time).map(&:id)
    end

    should "NOT return versions created before the range begins" do
      @version.created_at = Time.zone.parse("2017-10-09")
      @version.save!

      assert_does_not_contain Version.created_between(@start_time, @end_time), @version
    end

    should "NOT return versions after the range begins" do
      @version.created_at = Time.zone.parse("2017-11-11")
      @version.save!

      assert_does_not_contain Version.created_between(@start_time, @end_time), @version
    end
  end

  context "version reordering" do
    setup do
      @version = create(:version)
    end

    should "take the per-gem advisory lock before creating a version" do
      version = build(:version, rubygem: @version.rubygem)

      Rubygem.expects(:advisory_xact_lock!).with("rubygem_version_reorder", @version.rubygem.id).once
      version.expects(:reorder_versions).once

      version.save!
    end

    should "take the per-gem advisory lock and reorder versions when indexed changes" do
      Rubygem.expects(:advisory_xact_lock!).with("rubygem_version_reorder", @version.rubygem.id).once
      @version.expects(:reorder_versions).once

      @version.update!(indexed: false)
    end

    should "lock but not reorder versions when unrelated attributes change" do
      Rubygem.expects(:advisory_xact_lock!).with("rubygem_version_reorder", @version.rubygem.id).once
      @version.expects(:reorder_versions).never

      @version.update!(info_checksum_v2: "lala")
    end
  end

  context "status" do
    should "read an indexed row as published after backfill and leave indexed true" do
      version = create(:version, indexed: true)

      Maintenance::BackfillVersionStatusTask.process(version)

      assert_equal "published", version.reload.status
      assert_predicate version, :indexed?
    end

    should "read an unindexed row with yanked_at as yanked" do
      version = create(:version, :yanked)

      Maintenance::BackfillVersionStatusTask.process(version)

      assert_equal "yanked", version.reload.status
      assert_predicate version, :yanked?
      assert_predicate version.yanked_at, :present?
    end

    should "read an old unindexed row without a yank as pushing" do
      version = create(:version, indexed: false, yanked_at: nil, created_at: 11.minutes.ago)

      Maintenance::BackfillVersionStatusTask.process(version)

      assert_equal "pushing", version.reload.status
      refute_predicate version, :yanked?
      assert_nil version.deletion
    end

    should "leave an already classified row alone" do
      version = create(:version, indexed: false, yanked_at: nil, created_at: 11.minutes.ago, status: "pushing")

      Maintenance::BackfillVersionStatusTask.process(version)

      assert_equal "pushing", version.reload.status
    end

    should "mark a deletion with a null version_id as yanked" do
      version = create(:version, indexed: false, yanked_at: nil, created_at: 11.minutes.ago, status: nil)
      Deletion.insert!(
        {
          user_id: create(:user).id,
          rubygem: version.rubygem.name,
          number: version.number,
          platform: version.platform,
          ruby_abi: nil,
          created_at: Time.current,
          updated_at: Time.current
        }
      )

      Maintenance::BackfillVersionStatusTask.process(version)

      assert_equal "yanked", version.reload.status
    end

    should "treat a pushing row as pushing after the grace period" do
      version = create(:version, indexed: false, yanked_at: nil, created_at: 11.minutes.ago, status: "pushing")

      assert_includes Version.pushing, version
      refute_includes Version.yanked, version
    end

    should "roll back a publish that fails after the row is marked published" do
      RubygemFs.mock!
      version = create(:version, indexed: false, status: "staged", yanked_at: nil)
      body = "gem-bytes"
      spec = "spec-bytes"
      version.update_columns(
        sha256: Digest::SHA2.base64digest(body),
        spec_sha256: Digest::SHA2.base64digest(spec)
      )
      RubygemFs.instance.store(version.staged_gem_storage_key, body)
      RubygemFs.instance.store(version.staged_spec_storage_key, spec)
      AfterVersionWriteJob.any_instance.stubs(:perform).with do |version:|
        version.update!(indexed: true, status: Version::PUBLISHED, published_at: Time.now.utc)
        raise "disk full"
      end

      report = assert_error_reported(RuntimeError) do
        assert_equal :failed, version.publish_staged!
      end
      version.reload

      assert_equal "disk full", report.error.message
      assert_predicate report, :handled?
      assert_equal "staged", version.status
      refute_predicate version, :indexed
      assert_nil RubygemFs.instance.get(version.gem_storage_key)
      assert_nil RubygemFs.instance.get(version.spec_storage_key)
    end

    should "keep public bytes when another publish wins before cleanup" do
      version = staged_version_whose_publish_raises
      reloads = 0
      original_reload = version.method(:reload)
      version.define_singleton_method(:reload) do |*args, **kwargs|
        reloads += 1
        update_columns(indexed: true, status: "published", published_at: Time.current) if reloads > 1
        original_reload.call(*args, **kwargs)
      end

      assert_error_reported(RuntimeError) do
        assert_equal :failed, version.publish_staged!
      end

      assert_equal "gem-bytes", RubygemFs.instance.get(version.gem_storage_key)
      assert_equal "spec-bytes", RubygemFs.instance.get(version.spec_storage_key)
      assert_equal "published", version.reload.status
    end

    should "return failed and retry public-key cleanup when delete fails" do
      version = staged_version_whose_publish_raises
      RubygemFs.instance.stubs(:remove).raises(RubygemFs::S3::DeleteError, "failed to delete gems/gem")

      reports = capture_error_reports do
        assert_equal :failed, version.publish_staged!
      end
      version.reload

      assert_equal 2, reports.size
      assert_equal "staged", version.status
      refute_predicate version, :indexed
      assert_equal "gem-bytes", RubygemFs.instance.get(version.gem_storage_key)
      assert_equal "spec-bytes", RubygemFs.instance.get(version.spec_storage_key)
      assert_enqueued_with job: RemoveStagedPublicKeysJob, args: [version:]
    end

    should "skip deleting public bytes when the staged row is already gone" do
      version = staged_version_whose_publish_raises
      reloads = 0
      original_reload = version.method(:reload)
      version.define_singleton_method(:reload) do |*args, **kwargs|
        reloads += 1
        raise ActiveRecord::RecordNotFound if reloads > 1

        original_reload.call(*args, **kwargs)
      end

      assert_error_reported(RuntimeError) do
        assert_equal :failed, version.publish_staged!
      end

      assert_equal "gem-bytes", RubygemFs.instance.get(version.gem_storage_key)
      assert_equal "spec-bytes", RubygemFs.instance.get(version.spec_storage_key)
    end

    should "keep the row when discarding a staged version fails to delete storage" do
      version = create(:version, indexed: false, status: "staged", yanked_at: nil)
      RubygemFs.instance.stubs(:remove).raises(RubygemFs::S3::DeleteError, "failed to delete staged/gem")

      assert_raises(RubygemFs::S3::DeleteError) { version.discard_staged! }

      assert_equal "staged", version.reload.status
    end

    should "leave a published version in place when discard is requested" do
      version = create(:version, status: "published")

      assert_nil version.discard_staged!
      assert_equal "published", version.reload.status
      assert_predicate version, :indexed
    end

    should "keep an unclassified unindexed row in the legacy yanked scope" do
      version = create(:version, indexed: false, yanked_at: nil, created_at: 11.minutes.ago, status: nil)

      assert_includes Version.yanked, version
      assert_predicate version, :yanked?
    end
  end

  private

  def derived_abi(required_ruby_version, platform: "x86_64-linux")
    Version.ruby_abi_for(platform, required_ruby_version)
  end

  def create_content_addressable_version(rubygem, number:, platform:, ruby_abi:)
    create(:version,
           rubygem: rubygem,
           number: number,
           platform: platform,
           gem_platform: platform,
           ruby_abi: ruby_abi,
           required_ruby_version: "~> #{ruby_abi}.0",
           required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
           sha256: Digest::SHA2.base64digest([rubygem.name, number, platform, ruby_abi].join("-")))
  end

  def encoded_sha256_with_hex_prefix(hex_sha256)
    [[hex_sha256].pack("H*")].pack("m0")
  end

  def staged_version_whose_publish_raises
    RubygemFs.mock!
    version = create(:version, indexed: false, status: "staged", yanked_at: nil)
    body = "gem-bytes"
    spec = "spec-bytes"
    version.update_columns(
      sha256: Digest::SHA2.base64digest(body),
      spec_sha256: Digest::SHA2.base64digest(spec)
    )
    RubygemFs.instance.store(version.staged_gem_storage_key, body)
    RubygemFs.instance.store(version.staged_spec_storage_key, spec)
    AfterVersionWriteJob.any_instance.stubs(:perform).raises("disk full")
    version
  end
end
