# frozen_string_literal: true

class OrganizationTeam < ApplicationRecord
  belongs_to :organization, -> { unscope(where: :deleted_at) }, inverse_of: :organization_teams
  has_many :team_memberships, -> { order(:created_at, :id) },
    class_name: "OrganizationTeamMembership", dependent: :destroy, inverse_of: :organization_team
  has_many :memberships, through: :team_memberships

  validates :handle, presence: true,
    uniqueness: { case_sensitive: false, scope: :organization },
    length: { within: 2..40 },
    format: { with: Patterns::ORGANIZATION_HANDLE_PATTERN }

  validate :handle_not_reserved

  validates :name, presence: true,
    length: { within: 2..255 }

  validate :ensure_another_default_team_remains, on: :update, if: -> { default_changed?(from: true, to: false) }

  before_destroy :ensure_another_default_team, unless: :destroyed_by_association

  scope :default_teams, -> { where(default: true) }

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

  def to_param
    handle
  end

  def record_member_event!(tag, membership, actor)
    organization.record_event!(tag,
      team: handle, team_gid: to_gid,
      member: membership.user.display_handle, member_gid: membership.user.to_gid,
      actor: actor&.display_handle, actor_gid: actor&.to_gid)
  end

  private

  # Team handles are path segments under /organizations/:org/teams, so they
  # can't collide with the routes there (e.g. "new").
  def handle_not_reserved
    return unless Organization::Handle::RESTFUL_ACTIONS.include?(handle.to_s.downcase)

    errors.add(:handle, :reserved)
  end

  def other_default_team_exists?
    organization.organization_teams.default_teams.where.not(id:).exists?
  end

  def ensure_another_default_team
    return unless default_in_database

    organization.lock!
    return if other_default_team_exists?

    errors.add(:base, :last_default_team)
    throw :abort
  end

  def ensure_another_default_team_remains
    organization.lock!
    errors.add(:base, :last_default_team) unless other_default_team_exists?
  end
end
