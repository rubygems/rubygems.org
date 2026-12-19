# frozen_string_literal: true

require "test_helper"

class VersionsControllerTest < ActionController::TestCase
  context "GET to index" do
    setup do
      @rubygem = create(:rubygem)
      @versions = (1..5).map do
        create(:version, rubygem: @rubygem)
      end

      get :index, params: { rubygem_id: @rubygem.name }
    end

    should respond_with :success

    should "show all related versions" do
      @versions.each do |version|
        assert page.has_content?(version.number)
      end
    end
  end

  context "GET to index as an atom feed" do
    setup do
      @rubygem = create(:rubygem)
      @versions = (1..5).map do
        create(:version, rubygem: @rubygem)
      end
      @rubygem.reload

      get :index, params: { rubygem_id: @rubygem.name, format: "atom" }
    end

    should respond_with :success

    should "render correct gem information in the feed" do
      assert_select "feed > title", count: 1, text: /#{@rubygem.name}/
      assert_select "feed > updated", count: 1, text: @rubygem.updated_at.iso8601
    end

    should "render information about versions" do
      @versions.each do |v|
        assert_select "entry > title", count: 1, text: v.to_title
        assert_select "entry > link[href='#{rubygem_version_url(v.rubygem.slug, v.slug)}']", count: 1
        assert_select "entry > id", count: 1, text: rubygem_version_url(v.rubygem.slug, v.slug)
        # assert_select "entry > updated", :count => @versions.count, :text => v.created_at.iso8601
      end
    end
  end

  context "GET to index for gem with no versions" do
    setup do
      @rubygem = create(:rubygem)
      get :index, params: { rubygem_id: @rubygem.name }
    end

    should respond_with :success

    should "show not hosted notice" do
      assert page.has_content?("This gem is not currently hosted")
    end
    should "not show checksum" do
      assert page.has_no_content?("Sha 256 checksum")
    end
  end

  context "on GET to index - pluralization" do
    context "with one version" do
      setup do
        rubygem = create(:rubygem)
        create(:version, number: "1.1.2", rubygem: rubygem)
        get :index, params: { rubygem_id: rubygem.name }
      end

      should "use the singular version" do
        assert_select "[data-testid='versions-count']", text: /1 version\b/, count: 1
      end
    end

    context "with two versions" do
      setup do
        rubygem = create(:rubygem)
        create(:version, number: "1.1.2", rubygem: rubygem)
        create(:version, number: "1.1.3", rubygem: rubygem)
        get :index, params: { rubygem_id: rubygem.name }
      end

      should "use the plural version" do
        assert_select "[data-testid='versions-count']", text: /2 versions\b/, count: 1
      end
    end
  end

  context "on GET to index with imported versions" do
    setup do
      @built_at = Date.parse("2000-01-01")
      rubygem = create(:rubygem)
      create(:version, number: "1.1.2", rubygem: rubygem, created_at: Version::RUBYGEMS_IMPORT_DATE, built_at: @built_at)
      get :index, params: { rubygem_id: rubygem.name }
    end

    should respond_with :success

    should "show imported version number with an superscript asterisk and a tooltip" do
      tooltip_text = <<~NOTICE.squish
        This gem version was imported to RubyGems.org on July 25, 2009.
        The date displayed was specified by the author in the gemspec.
      NOTICE

      assert_select "[data-testid='version-date']", text: /January 01, 2000/, count: 1
      assert_select "[data-testid='version-date'] button sup", text: "*", count: 1
      assert_select "[data-testid='gem-versions'] a button", count: 0

      triggers = css_select("[data-testid='version-date'] button[aria-describedby]")

      assert_equal 1, triggers.size
      assert_select "##{triggers.first['aria-describedby']}[role='tooltip']", text: tooltip_text, count: 1
    end
  end

  context "on GET to index" do
    setup do
      @rubygem = create(:rubygem)
      @oldest_created_at = Date.parse("2010-01-01")
      create(:version, number: "1.1.2", rubygem: @rubygem, position: 0)
      create(:version, number: "1.1.1", rubygem: @rubygem, position: 1, created_at: @oldest_created_at)
    end

    should "get paginated result" do
      stub_const(Gemcutter, :VERSIONS_PER_PAGE, 1) do
        # first page only includes the version at position 0
        get :index, params: { rubygem_id: @rubygem.name }

        assert_response :success
        page_versions = css_select("[data-testid='gem-versions'] > li > div > span").map(&:text)

        assert_includes page_versions, "1.1.2"
        refute_includes page_versions, "1.1.1"
        assert_select "[data-testid='versions-count']", text: /2 versions since January 01, 2010/, count: 1

        # second page only includes the version at position 1
        get :index, params: { rubygem_id: @rubygem.name, page: 2 }

        assert_response :success
        page_versions = css_select("[data-testid='gem-versions'] > li > div > span").map(&:text)

        refute_includes page_versions, "1.1.2"
        assert_includes page_versions, "1.1.1"
        assert_select "[data-testid='versions-count']", text: /2 versions since January 01, 2010/, count: 1
      end
    end
  end

  context "On GET to show" do
    setup do
      @latest_version = create(:version, built_at: 1.week.ago, created_at: 1.day.ago)
      @rubygem = @latest_version.rubygem
      @versions = (1..5).map do
        create(:version, rubygem: @rubygem)
      end
      get :show, params: { rubygem_id: @rubygem.name, id: @latest_version.number }
    end

    should respond_with :success

    should "render info about the gem" do
      assert page.has_content?(@rubygem.name)
    end
    should "render the specified version" do
      assert page.has_content?(@latest_version.number)
    end
    should "render other related versions" do
      @versions.each do |version|
        assert page.has_content?(version.number)
      end
    end

    should "render the checksum version" do
      assert page.has_field?("gem_sha_256_checksum", with: @latest_version.sha256_hex)
    end
  end

  context "On GET to show for a version that is not the latest" do
    setup do
      @rubygem = create(:rubygem)
      create(:version, rubygem: @rubygem, number: "1.0.0")
      create(:version, rubygem: @rubygem, number: "2.0.0")
      latest = @rubygem.reload.most_recent_version
      @other = @rubygem.public_versions.find { |version| version != latest }
      get :show, params: { rubygem_id: @rubygem.name, id: @other.number }
    end

    should respond_with :success

    should "link to the latest version of the gem" do
      assert_select "a[href=?]", rubygem_path(@rubygem.slug), text: /Latest Version/
    end
  end

  context "On GET to show for the latest version" do
    setup do
      @rubygem = create(:rubygem)
      create(:version, rubygem: @rubygem, number: "1.0.0")
      create(:version, rubygem: @rubygem, number: "2.0.0")
      latest = @rubygem.reload.most_recent_version
      get :show, params: { rubygem_id: @rubygem.name, id: latest.number }
    end

    should respond_with :success

    should "not show the latest version button" do
      assert_select "a", text: /Latest Version/, count: 0
    end
  end

  context "On GET to show with *a* yanked version" do
    setup do
      @version = create(:version, number: "1.0.1")
      create(:ownership, rubygem: @version.rubygem, user: create(:user, handle: "johndoe"))
      create(:version, number: "1.0.2", rubygem: @version.rubygem, indexed: false)
      get :show, params: { rubygem_id: @version.rubygem.name, id: "1.0.2" }
    end

    should respond_with :success

    should "show yanked notice" do
      assert page.has_content?("This version has been yanked")
    end

    should "render other versions" do
      assert page.has_content?("Versions")
      assert page.has_content?(@version.number)

      assert page.has_css?("[data-testid='version-date']", text: @version.authored_at.to_date.to_fs(:long))
    end

    should "renders owner gems overview link" do
      assert page.has_selector?("a[href='#{profile_path('johndoe')}']")
    end
  end

  context "with content-addressable versions" do
    setup do
      @rubygem = create(:rubygem, name: "content-addressable-test")
      @newest = create_content_addressable_version(number: "0.2.0", platform: "arm64-darwin", ruby_abi: "4.0")
      @source = create(:version, rubygem: @rubygem, number: "0.1.0")
      @fat = create(:version, rubygem: @rubygem, number: "0.1.0", platform: "arm64-darwin", gem_platform: "arm64-darwin")
      @arm64 = create_content_addressable_version(number: "0.1.0", platform: "arm64-darwin", ruby_abi: "4.0")
      @x86 = create_content_addressable_version(number: "0.1.0", platform: "x86_64-linux", ruby_abi: "3.3")
    end

    should "use display order" do
      get :index, params: { rubygem_id: @rubygem.name }

      assert_response :success
      assert_equal [@newest, @source, @fat, @arm64, @x86].map { |version| rubygem_version_path(@rubygem.slug, version.slug) }, version_link_paths
    end

    should "link previous and next versions by slug in display order" do
      get :show, params: { rubygem_id: @rubygem.name, id: @newest.slug }

      assert_response :success
      assert_select "[data-testid='version-navigation'] a[href=?]",
                    rubygem_version_path(@rubygem.slug, @source.slug), text: /Previous version/
      assert_select "[data-testid='version-navigation'] a", text: /Next version/, count: 0

      get :show, params: { rubygem_id: @rubygem.name, id: @fat.slug }

      assert_response :success
      assert_select "[data-testid='version-navigation'] a[href=?]",
                    rubygem_version_path(@rubygem.slug, @source.slug), text: /Next version/
      assert_select "[data-testid='version-navigation'] a[href=?]",
                    rubygem_version_path(@rubygem.slug, @arm64.slug), text: /Previous version/
    end
  end

  context "On GET to show with advisories" do
    setup do
      @rubygem = create(:rubygem, name: "actionpack")
      create(:version, rubygem: @rubygem, number: "1.0.0")
      create(:version, rubygem: @rubygem, number: "2.0.0")
      create(:advisory, :with_rubygem, rubygem: @rubygem,
             ranges: ["introduced" => "1.0.0", "fixed" => "2.0.0"],
             summary: "XSS in Action Pack",
             identifier: "GHSA-test-vers-0001")
    end

    should "show the advisory on an affected version page" do
      get :show, params: { rubygem_id: @rubygem.name, id: "1.0.0" }

      assert page.has_css?("#advisories[data-testid='gem-advisories']")
      assert page.has_content?("XSS in Action Pack")
    end

    should "not show the advisory on a patched version page" do
      get :show, params: { rubygem_id: @rubygem.name, id: "2.0.0" }

      refute page.has_css?("[data-testid='gem-advisories']")
    end
  end

  context "On GET to index with advisories" do
    setup do
      @rubygem = create(:rubygem, name: "actionpack")
      create(:version, rubygem: @rubygem, number: "1.0.0")
      create(:version, rubygem: @rubygem, number: "2.0.0")
      create(:advisory, :with_rubygem, rubygem: @rubygem,
             ranges: ["introduced" => "1.0.0", "fixed" => "2.0.0"],
             identifier: "GHSA-test-idx-0001")
    end

    should "mark affected versions with a warning tooltip" do
      get :index, params: { rubygem_id: @rubygem.name }

      warning = css_select("[data-testid='version-vulnerability'] a[aria-describedby]").sole

      assert_equal rubygem_version_path(@rubygem.slug, "1.0.0", anchor: "advisories"), warning["href"]
      assert_select "[data-testid='version-vulnerability'] svg", count: 1
      assert_select "##{warning['aria-describedby']}[role='tooltip'].left-full", text: "vulnerable", count: 1
    end

    should "use a yellow warning when no affecting advisory is critical" do
      get :index, params: { rubygem_id: @rubygem.name }

      assert_select "[data-testid='version-vulnerability'] a.text-yellow-700[aria-label='vulnerable']", count: 1
      assert_select "[data-testid='version-vulnerability'] use[href$='#warning']", count: 1
      assert_select "[data-testid='version-vulnerability'] a.text-red-600", count: 0
    end

    should "use a red warning when an affecting advisory is critical" do
      create(:advisory, :with_rubygem, rubygem: @rubygem, severity: :critical,
             ranges: ["introduced" => "1.0.0", "fixed" => "2.0.0"],
             identifier: "GHSA-test-idx-0002")

      get :index, params: { rubygem_id: @rubygem.name }

      assert_select "[data-testid='version-vulnerability'] a.text-red-600[aria-label='critically vulnerable']", count: 1
      assert_select "[data-testid='version-vulnerability'] use[href$='#error']", count: 1
      assert_select "[role='tooltip']", text: "critically vulnerable", count: 1
      assert_select "[data-testid='version-vulnerability'] a.text-yellow-700", count: 0
    end
  end

  context "with a staged version" do
    setup do
      @rubygem = create(:rubygem)
      @published = create(:version, rubygem: @rubygem, number: "1.0.0")
      @staged = create(:version, rubygem: @rubygem, number: "1.0.1", indexed: false, status: "staged")
    end

    should "leave the staged number off the history" do
      get :index, params: { rubygem_id: @rubygem.name }

      assert_response :success
      assert page.has_content?(@published.number)
      refute page.has_content?(@staged.number)
    end

    should "not find the staged version" do
      get :show, params: { rubygem_id: @rubygem.name, id: @staged.number }

      assert_response :not_found
    end

    should "still open a yanked version" do
      yanked = create(:version, :yanked, rubygem: @rubygem, number: "0.9.0")

      get :show, params: { rubygem_id: @rubygem.name, id: yanked.number }

      assert_response :success
    end
  end

  private

  def create_content_addressable_version(number:, platform:, ruby_abi:)
    create(:version,
           rubygem: @rubygem,
           number: number,
           platform: platform,
           gem_platform: platform,
           ruby_abi: ruby_abi,
           required_ruby_version: "~> #{ruby_abi}.0",
           required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
           sha256: Digest::SHA2.base64digest([@rubygem.name, number, platform, ruby_abi].join("-")))
  end

  def version_link_paths
    css_select("[data-testid='gem-versions'] a").pluck("href").uniq
  end
end
