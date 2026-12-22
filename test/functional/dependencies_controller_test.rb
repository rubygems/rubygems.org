# frozen_string_literal: true

require "test_helper"

class DependenciesControllerTest < ActionController::TestCase
  setup do
    @version = create(:version)
    @rubygem = @version.rubygem

    @dep_rubygem = create(:rubygem)

    ["1.0.2", "2.4.3", "4.5.6"].map do |ver_number|
      create(:version, number: ver_number, rubygem: @dep_rubygem, indexed: true)
    end

    create(:dependency,
      requirements: "<= 4.0.0",
      scope: :runtime,
      rubygem: @dep_rubygem,
      version: @version)
  end

  def request_endpoint(rubygem, version, format = "html")
    get :show, params: { rubygem_id: rubygem, version_id: version, format: format }
  end

  def render_str_call(scope, dependencies)
    local_var = { scope: scope, dependencies: dependencies, gem_name: @rubygem.name }
    DependenciesController.renderer.new(
      {
        "HTTP_HOST" => "test.host"
      }
    ).render(partial: "dependencies/dependencies", formats: [:html], locals: local_var)
  end

  context "GET to show in html" do
    setup do
      request_endpoint(@rubygem.name, @version.number)
    end

    should respond_with :success

    should "render gem name" do
      assert page.has_content?(@rubygem.name)
    end
    should "render the specified version" do
      assert page.has_content?(@version.number)
    end
    should "render dependencies of gem" do
      @version.dependencies.each do |dependency|
        assert page.has_content?(dependency.rubygem.name)
      end
    end

    context "with a unresolvable dependency" do
      setup do
        @dependency = create(:dependency, :unresolved, version: @version)
        request_endpoint(@rubygem.name, @version.number)
      end
      should respond_with :success

      should "render gem name" do
        assert page.has_content?(@rubygem.name)
      end
      should "render the unresolved dependency without a link" do
        assert page.has_content?(@dependency.name)
        refute page.has_link?(@dependency.name)
      end
    end

    context "with a dependency that has a missing rubygem" do
      setup do
        @missing_dependency = create(:dependency, :runtime, version: @version)
        @missing_dependency.update_attribute(:requirements, "= 1.2.0")
        @missing_dependency.rubygem.update_column(:name, "missing")
        @missing_dependency.update_column(:rubygem_id, nil)

        request_endpoint(@rubygem.name, @version.number)
      end

      should respond_with :success
      should "show dependencies that have a rubygem along with the missing one's requirements" do
        assert page.has_content?(@dep_rubygem.name)
        assert page.has_content?("1.2.0")
      end
    end

    should "mark the dependencies tab as the current tab" do
      assert page.has_selector?("a[aria-current='page']", text: "Dependencies")
    end

    should "render the gem sidebar" do
      assert page.has_selector?("h1", text: @rubygem.name)
      assert page.has_link?("Subscribe")
    end

    should "cache reverse dependencies across versions of the same gem" do
      Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)

      second_version = create(:version, rubygem: @rubygem, number: "2.0.0")
      low_dep = create(:rubygem, downloads: 10)
      mid_dep = create(:rubygem, downloads: 50)
      high_dep = create(:rubygem, downloads: 100)
      create(:dependency, :runtime, version: create(:version, rubygem: low_dep), rubygem: @rubygem)
      create(:dependency, :runtime, version: create(:version, rubygem: mid_dep), rubygem: @rubygem)
      create(:dependency, :runtime, version: create(:version, rubygem: high_dep), rubygem: @rubygem)

      request_endpoint(@rubygem.name, @version.number)

      assert_response :success
      assert_equal(
        [high_dep.name, mid_dep.name, low_dep.name],
        page.all("section:last-of-type tbody tr td:first-child a").map { |a| a.text.split.first }
      )

      newer_dep = create(:rubygem, downloads: 1_000)
      create(:dependency, :runtime, version: create(:version, rubygem: newer_dep), rubygem: @rubygem)

      request_endpoint(@rubygem.name, second_version.number)

      assert_response :success
      assert_equal(
        [high_dep.name, mid_dep.name, low_dep.name],
        page.all("section:last-of-type tbody tr td:first-child a").map { |a| a.text.split.first }
      )

      mid_dep.destroy!

      request_endpoint(@rubygem.name, second_version.number)

      assert_response :success
      assert_equal(
        [high_dep.name, low_dep.name],
        page.all("section:last-of-type tbody tr td:first-child a").map { |a| a.text.split.first }
      )
    end

    should "cache dependency versions across requests and prefer matching platforms with fallback" do
      Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)

      request_endpoint(@rubygem.name, @version.number)

      assert_response :success
      assert page.has_link?(href: "/gems/#{@dep_rubygem.name}/versions/2.4.3")

      create(:version, number: "3.0.0", rubygem: @dep_rubygem, indexed: true)
      platform_dep = create(:rubygem)
      create(:version, number: "2.0.0", platform: "ruby", rubygem: platform_dep, indexed: true)
      create(:version, number: "1.5.0", platform: "x86_64-linux", rubygem: platform_dep, indexed: true)
      create(:version, number: "1.0.0", platform: "x86_64-linux", rubygem: platform_dep, indexed: true)

      linux_version = create(:version, rubygem: @rubygem, number: "2.0.0", platform: "x86_64-linux")
      create(:dependency, requirements: "<= 4.0.0", scope: :runtime, rubygem: @dep_rubygem, version: linux_version)
      create(:dependency, requirements: ">= 1.0.0", scope: :runtime, rubygem: platform_dep, version: linux_version)

      request_endpoint(@rubygem.name, linux_version.slug)

      assert_response :success
      assert page.has_link?(href: "/gems/#{@dep_rubygem.name}/versions/2.4.3")
      assert page.has_link?(href: "/gems/#{platform_dep.name}/versions/1.5.0-x86_64-linux")

      request_endpoint(@rubygem.name, linux_version.slug)

      assert_response :success
      assert page.has_link?(href: "/gems/#{@dep_rubygem.name}/versions/2.4.3")
      assert page.has_link?(href: "/gems/#{platform_dep.name}/versions/1.5.0-x86_64-linux")
    end

    context "with an invalid version that makes a valid gem full name" do
      setup do
        prefix = create(:version, rubygem: build(:rubygem, name: "foo"), number: "0.1.0", platform: "ruby")
        create(:version, rubygem: build(:rubygem, name: "foo-bar"), number: "0.1.0", platform: "ruby")
        request_endpoint(prefix.rubygem.name, "bar-0.1.0")
      end

      should respond_with :not_found
    end
  end

  context "GET to show in json" do
    setup do
      @dep_rubygem_two = create(:rubygem)
      create(:version, number: "1.2.3", rubygem: @dep_rubygem_two)

      create(:dependency,
        requirements: ">= 0",
        scope: :development,
        rubygem: @dep_rubygem_two,
        version: @version)

      request_endpoint(@rubygem.name, @version.slug, "json")
      @response = JSON.parse(@response.body)
    end

    should respond_with :success
    should "return json with valid response" do
      dependencies = {
        "runtime" => [[@dep_rubygem.name, "2.4.3", "<= 4.0.0"]],
        "development" => [[@dep_rubygem_two.name, "1.2.3", ">= 0"]]
      }
      run = render_str_call("runtime", dependencies)
      dev = render_str_call("development", dependencies)

      assert_equal run, @response["run_html"]
      assert_equal dev, @response["dev_html"]
    end
  end
end
