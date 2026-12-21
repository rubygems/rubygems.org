# frozen_string_literal: true

class Organizations::Teams::GemsController < Organizations::BaseController
  before_action :render_not_found, unless: :organization_teams_enabled?
  before_action :find_team

  rescue_from Pundit::NotAuthorizedError, with: :render_not_found

  def create
    authorize @team, :assign_gem?
    rubygems = @team.assignable_rubygems.where(id: params.permit(rubygem_ids: [])[:rubygem_ids])

    return redirect_to organization_team_path(@organization, @team), alert: t(".none_selected") if rubygems.none?

    assigned = @team.assign_rubygems!(rubygems, actor: current_user)
    redirect_to organization_team_path(@organization, @team), notice: t(".assigned", count: assigned.size)
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid, ActiveRecord::InvalidForeignKey, ActiveRecord::RecordNotFound
    redirect_to organization_team_path(@organization, @team), alert: t(".conflict")
  end

  def destroy
    authorize @team, :unassign_gem?
    rubygem = @team.rubygems.find_by!(name: params.expect(:id))

    @team.unassign_rubygem!(rubygem, actor: current_user)
    redirect_to organization_team_path(@organization, @team), notice: t(".unassigned", name: rubygem.name)
  end

  private

  def organization_teams_enabled?
    FeatureFlag.enabled?(FeatureFlag::ORGANIZATION_TEAMS, @organization)
  end

  def find_team
    @team = @organization.organization_teams.find_by_case_insensitive_handle!(params.expect(:team_id))
  end
end
