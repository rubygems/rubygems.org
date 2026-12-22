# frozen_string_literal: true

class Advisory < ApplicationRecord
  belongs_to :rubygem, primary_key: :name, foreign_key: :rubygem_name, optional: true, inverse_of: :advisories

  attribute :ranges, :jsonb

  validates :type, :identifier, :rubygem_name, :summary, :url, :modified_at, presence: true
  validates :identifier, uniqueness: { scope: %i[type rubygem_name] }

  scope :current, -> { where(withdrawn_at: nil) }
  scope :visible, -> { current.where(type: SOURCES.map(&:sti_name)) }

  SOURCES = [OSV].freeze

  def affects?(version)
    gem_version = to_gem_version(version)
    return false if gem_version.nil? || ranges.blank?

    affects_gem_version?(gem_version)
  end

  private

  def affects_gem_version?(gem_version)
    ranges.any? { |range| range_includes?(range, gem_version) }
  end

  def to_gem_version(version)
    return version if version.is_a?(Gem::Version)

    number = version.respond_to?(:number) ? version.number : version
    Gem::Version.new(number.to_s)
  rescue ArgumentError
    nil
  end

  def range_includes?(_range, _gem_version)
    raise NotImplementedError, "#{self.class} must implement #range_includes?"
  end
end
