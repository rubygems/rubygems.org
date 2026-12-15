# frozen_string_literal: true

class Organizations::Teams::GemsComponentPreview < Lookbook::Preview
  layout "hammy_component_preview"

  # @param can_manage toggle "can_manage"
  def default(can_manage: true)
    organization = Organization.new(handle: "acme", name: "Acme")
    team = OrganizationTeam.new(handle: "core", name: "Core Team", organization:)

    render Organizations::Teams::GemsComponent.new(
      team:,
      rubygems: [rubygem(1, "acme-client", "1.2.0"), rubygem(2, "acme.rails", "0.9.1")],
      assignable_rubygems: [rubygem(3, "acme-logger", "0.4.1"), rubygem(4, "acme-cli", "3.0.0"), rubygem(5, "acme-test", nil)],
      other_team_counts: { 3 => 2, 4 => 1 },
      can_manage:
    )
  end

  private

  def rubygem(id, name, number)
    Rubygem.new(id:, name:).tap do |rubygem|
      rubygem.association(:latest_version).target = number && Version.new(number:, created_at: Time.zone.local(2026, 11, 1))
    end
  end
end
