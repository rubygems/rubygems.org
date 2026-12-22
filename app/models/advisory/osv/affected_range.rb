# frozen_string_literal: true

class Advisory::OSV::AffectedRange
  attr_reader :introduced, :fixed, :last_affected, :introduced_bound

  def initialize(introduced: nil, fixed: nil, last_affected: nil)
    @introduced = introduced
    @fixed = fixed
    @last_affected = last_affected
    @unbounded_lower = introduced == "0"
    @introduced_bound = @unbounded_lower ? nil : parse_bound(introduced)
    @has_fixed = !fixed.nil?
    @fixed_bound = @has_fixed ? parse_bound(fixed) : nil
    @has_last_affected = !@has_fixed && !last_affected.nil?
    @last_affected_bound = @has_last_affected ? parse_bound(last_affected) : nil
    @valid = valid_bounds?
    freeze
  end

  def include?(gem_version)
    return false unless @valid
    return false unless @unbounded_lower || gem_version >= @introduced_bound
    return gem_version < @fixed_bound if @has_fixed
    return gem_version <= @last_affected_bound if @has_last_affected

    true
  end

  def exact?
    @valid && @has_last_affected && !@unbounded_lower && @introduced_bound == @last_affected_bound
  end

  def as_json(*)
    {
      "introduced" => introduced,
      "fixed" => fixed,
      "last_affected" => last_affected
    }.compact
  end

  private

  def valid_bounds?
    (@unbounded_lower || !@introduced_bound.nil?) &&
      (!@has_fixed || !@fixed_bound.nil?) &&
      (!@has_last_affected || !@last_affected_bound.nil?)
  end

  def parse_bound(value)
    return nil if value.blank?

    Gem::Version.new(value.to_s)
  rescue ArgumentError
    nil
  end
end
