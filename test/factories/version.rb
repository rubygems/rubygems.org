# frozen_string_literal: true

FactoryBot.define do
  factory :version do
    authors { ["Joe User"] }
    built_at { 1.day.ago }
    description { "Some awesome gem" }
    indexed { true }
    status do
      if indexed
        "published"
      elsif yanked_at.present?
        "yanked"
      else
        "pushing"
      end
    end
    metadata { { "foo" => "bar" } }
    number
    canonical_number { Gem::Version.new(number).canonical_segments.join(".") }
    platform { "ruby" }
    gem_platform { Gem::Platform.new(platform).to_s }
    required_rubygems_version { ">= 2.6.3" }
    required_ruby_version { ">= 2.0.0" }
    licenses { "MIT" }
    requirements { "Opencv" }
    rubygem
    size { 1024 }
    # In reality sha256 is different for different version
    # sha256 is calculated in Pusher, we don't use pusher to create versions in tests
    sha256 { "tdQEXD9Gb6kf4sxqvnkjKhpXzfEE96JucW4KHieJ33g=" }
    spec_sha256 { Digest::SHA2.base64digest("#{rubygem.name}-#{number}-#{platform}") }

    trait :reindex do
      after(:create) do |version|
        version.rubygem.reindex(refresh: true)
      end
    end

    trait :yanked do
      indexed { false }
      yanked_at { Time.now.utc }
    end

    trait :mfa_required do
      metadata { { "rubygems_mfa_required" => "true" } }
    end

    after(:create) do |version|
      if version.indexed? && version.published_at.nil?
        version.update_column(:published_at, version.created_at)
        version.published_at = version.created_at
      end
      if version.info_checksum_v2.blank?
        checksum = GemInfo.new(version.rubygem.name).info_checksum
        version.update_attribute :info_checksum_v2, checksum
      end
    end
  end
end
