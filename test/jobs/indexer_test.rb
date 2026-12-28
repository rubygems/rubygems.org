# frozen_string_literal: true

require "test_helper"

class IndexerTest < ActiveJob::TestCase
  def index(key)
    Marshal.load(Zlib.gunzip(RubygemFs.instance.get(key))).map { |name, version, platform| [name, version.to_s, platform] } # rubocop:disable Security/MarshalLoad
  end

  test "uploads the specs indexes in gem name order, oldest version first" do
    zeta = create(:rubygem, name: "Zeta")
    first = create(:rubygem, name: "first")
    second = create(:rubygem, name: "second")

    create(:version, rubygem: zeta, number: "1.0")
    create(:version, rubygem: zeta, number: "2.0", indexed: false)
    create(:version, rubygem: first, number: "0.0.1")
    create(:version, rubygem: first, number: "0.0.2")
    create(:version, rubygem: second, number: "0.0.2", platform: "java")
    create(:version, rubygem: second, number: "0.0.2.pre", platform: "java", prerelease: true)
    create(:version, rubygem: second, number: "0.0.2", platform: "x86_64-linux-musl", gem_platform: "x86_64-linux-musl",
      required_ruby_version: "~> 3.4.0", required_rubygems_version: Version::CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION,
      ruby_abi: "3.4", sha256: Digest::SHA2.base64digest("second-0.0.2-x86_64-linux-musl"))

    Indexer.perform_now

    assert_equal [
      %w[first 0.0.1 ruby],
      %w[first 0.0.2 ruby],
      %w[second 0.0.2 java],
      %w[Zeta 1.0 ruby]
    ], index("specs.4.8.gz")
    assert_equal [
      %w[first 0.0.2 ruby],
      %w[second 0.0.2 java],
      %w[Zeta 1.0 ruby]
    ], index("latest_specs.4.8.gz")
    assert_equal [%w[second 0.0.2.pre java]], index("prerelease_specs.4.8.gz")
  end
end
