# frozen_string_literal: true

class Advisory::OSV < Advisory
  enum :severity, { low: "low", moderate: "moderate", high: "high", critical: "critical" }, validate: { allow_nil: true }

  def malware?
    identifier.to_s.start_with?("MAL-")
  end

  private

  def affects_gem_version?(gem_version)
    exact_segments, interval_ranges = compiled_ranges
    return true if exact_segments.include?(gem_version.canonical_segments)

    interval_ranges.any? { |range| range.include?(gem_version) }
  end

  def compiled_ranges
    return @compiled_ranges if @compiled_ranges_source.equal?(ranges)

    exact_segments = Set.new
    interval_ranges = []

    ranges.each do |range|
      parsed = AffectedRange.new(
        introduced: range["introduced"],
        fixed: range["fixed"],
        last_affected: range["last_affected"]
      )
      if parsed.exact?
        exact_segments.add(parsed.introduced_bound.canonical_segments)
      else
        interval_ranges << parsed
      end
    end

    @compiled_ranges_source = ranges
    @compiled_ranges = [exact_segments, interval_ranges]
  end
end
