# frozen_string_literal: true

class OrganizationTeam < ApplicationRecord
  belongs_to :organization, -> { unscope(where: :deleted_at) }, inverse_of: :organization_teams
  has_many :team_memberships, -> { order(:created_at, :id) },
    class_name: "OrganizationTeamMembership", dependent: :destroy, inverse_of: :organization_team
  has_many :memberships, through: :team_memberships
  has_many :team_gem_responsibilities, -> { order(:created_at, :id) },
    dependent: :destroy, inverse_of: :organization_team
  has_many :rubygems, through: :team_gem_responsibilities

  validates :handle, presence: true,
    uniqueness: { case_sensitive: false, scope: :organization },
    length: { within: 2..40 },
    format: { with: Patterns::ORGANIZATION_HANDLE_PATTERN }

  validate :handle_not_reserved

  validates :name, presence: true,
    length: { within: 2..255 }

  def save_with_creation_event(actor:)
    return false unless new_record?

    transaction do
      save && organization.record_event!(Events::OrganizationEvent::TEAM_CREATED,
        team: handle, team_gid: to_gid,
        created_by: actor.display_handle, actor_gid: actor.to_gid)
    end
  end

  def add_members!(memberships, actor:)
    transaction do
      memberships.map do |membership|
        team_memberships.create!(membership:).tap do
          record_member_event!(Events::OrganizationEvent::TEAM_MEMBER_ADDED, membership, actor)
        end
      end
    end
  end

  def remove_member!(membership, actor:)
    team_memberships.find_by!(membership:).destroy_with_removed_event!(actor:)
  end

  def addable_memberships
    organization.memberships
      .where.not(id: team_memberships.select(:membership_id))
      .joins(:user).includes(:user).order("users.handle")
  end

  def assign_rubygems!(rubygems, actor:)
    transaction do
      lock!
      ids = rubygems.map(&:id)
      locked = Rubygem.where(id: ids).order(:id).lock.to_a
      raise ActiveRecord::RecordNotFound.new("Rubygem not found", Rubygem.name) if locked.size < ids.uniq.size
      assigned_ids = team_gem_responsibilities.where(rubygem: locked).pluck(:rubygem_id)
      locked.reject { assigned_ids.include?(it.id) }.map do |rubygem|
        team_gem_responsibilities.create!(rubygem:).tap do
          record_gem_event!(Events::OrganizationEvent::TEAM_GEM_ASSIGNED, rubygem, actor)
        end
      end
    end
  end

  def unassign_rubygem!(rubygem, actor:)
    transaction do
      lock!
      team_gem_responsibilities.find_by!(rubygem:).destroy!.tap do
        record_gem_event!(Events::OrganizationEvent::TEAM_GEM_UNASSIGNED, rubygem, actor)
      end
    end
  end

  def assignable_rubygems
    organization.rubygems.with_versions
      .where.not(id: team_gem_responsibilities.select(:rubygem_id))
      .order(:name)
  end

  def other_team_counts(rubygems)
    TeamGemResponsibility.where(rubygem: rubygems).where.not(organization_team: self).group(:rubygem_id).count
  end

  def to_param
    handle
  end

  def record_member_event!(tag, membership, actor)
    organization.record_event!(tag,
      team: handle, team_gid: to_gid,
      member: membership.user.display_handle, member_gid: membership.user.to_gid,
      actor: actor.display_handle, actor_gid: actor.to_gid)
  end

  private

  def record_gem_event!(tag, rubygem, actor)
    organization.record_event!(tag,
      team: handle, team_gid: to_gid,
      rubygem: rubygem.name, rubygem_gid: rubygem.to_gid,
      actor: actor.display_handle, actor_gid: actor.to_gid)
  end

  # Team handles are path segments under /organizations/:org/teams, so they
  # can't collide with the routes there (e.g. "new").
  def handle_not_reserved
    return unless Organization::Handle::RESTFUL_ACTIONS.include?(handle.to_s.downcase)

    errors.add(:handle, :reserved)
  end
end
