# frozen_string_literal: true

class Organization < ApplicationRecord
  include Events::Recordable

  DEFAULT_TEAM_NAME = "All Organization Members"
  DEFAULT_TEAM_HANDLE = "all-members"

  validates :handle, presence: true,
    uniqueness: { case_sensitive: false },
    length: { within: 2..40 },
    format: { with: Patterns::ORGANIZATION_HANDLE_PATTERN }
  validates :name, presence: true, length: { within: 2..255 }
  validate :handle_not_reserved

  has_many :memberships, -> { where.not(confirmed_at: nil) }, dependent: :destroy, inverse_of: :organization
  has_many :unconfirmed_memberships, -> { where(confirmed_at: nil) }, class_name: "Membership", dependent: :destroy, inverse_of: :organization
  has_many :memberships_including_unconfirmed, class_name: "Membership", dependent: :destroy, inverse_of: :organization
  has_many :users, through: :memberships
  has_many :push_notifiable_members, ->(org) { org.users.push_notifiable_members }, through: :memberships, source: :user
  has_many :rubygems, dependent: :nullify
  has_many :gem_name_reservations, dependent: :destroy
  has_many :organization_teams, dependent: :destroy, inverse_of: :organization do
    def find_by_case_insensitive_handle!(handle)
      find_by!("lower(handle) = lower(?)", handle)
    end
  end
  has_many :prefix_reservations, dependent: :destroy
  has_many :audits, as: :auditable, dependent: :nullify
  has_one :organization_onboarding, foreign_key: :onboarded_organization_id, inverse_of: :organization, dependent: :destroy

  default_scope { not_deleted }
  scope :not_deleted, -> { where(deleted_at: nil) }
  scope :deleted, -> { unscoped.where.not(deleted_at: nil) }

  after_create do
    record_event!(Events::OrganizationEvent::CREATED, actor_gid: memberships.first&.to_gid)
  end

  after_create do
    create_default_team!(actor: memberships.find(&:owner?)&.user)
  end

  def create_default_team!(actor:)
    transaction do
      handle = (1..).lazy.map { |i| i == 1 ? DEFAULT_TEAM_HANDLE : "#{DEFAULT_TEAM_HANDLE}-#{i}" }
        .find { |candidate| !organization_teams.exists?(["lower(handle) = ?", candidate]) }
      organization_teams.create!(name: DEFAULT_TEAM_NAME, handle: handle, default: true).tap do |team|
        record_event!(Events::OrganizationEvent::TEAM_CREATED,
          team: team.handle, team_gid: team.to_gid,
          created_by: actor&.display_handle, actor_gid: actor&.to_gid)
      end
    end
  end

  def add_to_default_teams!(membership, actor:)
    return [] unless membership.confirmed?

    transaction do
      self.class.unscoped.lock.where(id:).pick(:id)
      organization_teams.default_teams.where.not(id: membership.organization_team_memberships.select(:organization_team_id)).map do |team|
        team.team_memberships.create!(membership:).tap do
          team.record_member_event!(Events::OrganizationEvent::TEAM_MEMBER_ADDED, membership, actor)
        end
      end
    end
  end

  def add_new_rubygem!(rubygem, actor:)
    transaction do
      rubygem.update!(organization: self)
      rubygem.record_event!(Events::RubygemEvent::ORGANIZATION_ADDED,
        organization: handle, organization_gid: to_gid,
        added_by: actor.display_handle, actor_gid: actor.to_gid)
      record_event!(Events::OrganizationEvent::RUBYGEM_ADDED,
        rubygem: rubygem.name, rubygem_gid: rubygem.to_gid,
        added_by: actor.display_handle, actor_gid: actor.to_gid)
    end
  end

  def user_is_member?(user)
    memberships.exists?(user: user)
  end

  def self.find_by_handle(handle)
    return where("lower(handle) IN (?)", handle.map(&:downcase)) if handle.is_a?(Array)

    find_by("lower(handle) = lower(?)", handle)
  end

  def self.find_by_handle!(handle)
    result = find_by_handle(handle)

    raise ActiveRecord::RecordNotFound if handle.is_a?(Array) && result.empty?

    result || raise(ActiveRecord::RecordNotFound)
  end

  def to_param
    handle
  end

  def flipper_id
    "org:#{handle}"
  end

  def gem_name_reservations_unlimited?
    FeatureFlag.enabled?(FeatureFlag::UNLIMITED_GEM_NAME_RESERVATIONS, self)
  end

  def gem_name_reservation_limit
    GemNameReservation::ORGANIZATION_LIMIT unless gem_name_reservations_unlimited?
  end

  def gem_name_reservations_remaining
    return if gem_name_reservations_unlimited?

    [GemNameReservation::ORGANIZATION_LIMIT - gem_name_reservations.count, 0].max
  end

  private

  def handle_not_reserved
    return if handle.blank?

    return unless Organization::Handle.reserved?(handle)

    errors.add(:handle, "is reserved and cannot be used")
  end
end
