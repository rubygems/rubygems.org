# frozen_string_literal: true

require "test_helper"

class Organizations::GemRowComponentTest < ComponentTest
  setup do
    @rubygem = create(:rubygem, name: "my-gem", number: "1.2.3", downloads: 42_000).reload
  end

  should "show the gem name, latest version and download count" do
    render Organizations::GemRowComponent.new(rubygem: @rubygem)

    assert_selector "[data-testid=gem-row-name]", text: "my-gem"
    assert_selector "code", text: "1.2.3"
    assert_text "42,000"
  end

  should "show the given version instead of the most recent one" do
    older = create(:version, rubygem: @rubygem, number: "0.9.0")
    render Organizations::GemRowComponent.new(rubygem: @rubygem, version: older)

    assert_selector "code", text: "0.9.0"
    assert_no_text "1.2.3"
  end

  should "show only the name and downloads for a gem without versions" do
    render Organizations::GemRowComponent.new(rubygem: create(:rubygem, name: "no-versions"))

    assert_selector "[data-testid=gem-row-name]", text: "no-versions"
    assert_no_selector "code"
  end

  should "show the latest version's release date" do
    render Organizations::GemRowComponent.new(rubygem: @rubygem)

    assert_text ApplicationController.helpers.nice_date_for(@rubygem.most_recent_version.authored_at)
  end
end
