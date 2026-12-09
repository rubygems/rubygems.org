# frozen_string_literal: true

class Maintenance::BackfillDefaultOrganizationTeamsTask < MaintenanceTasks::Task
  def collection
    Organization.where.not(id: OrganizationTeam.default_teams.select(:organization_id))
  end

  def process(organization)
    organization.with_lock do
      next if organization.deleted_at || organization.organization_teams.default_teams.exists?

      organization.create_default_team!(actor: nil, handle: next_available_handle(organization))

      organization.memberships.find_each do |membership|
        organization.add_to_default_teams!(membership, actor: nil)
      end
    end
  end

  private

  def next_available_handle(organization)
    (1..).lazy.map { |i| i == 1 ? Organization::DEFAULT_TEAM_HANDLE : "#{Organization::DEFAULT_TEAM_HANDLE}-#{i}" }
      .find { |candidate| !organization.organization_teams.exists?(["lower(handle) = ?", candidate]) }
  end
end
