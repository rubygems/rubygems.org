# frozen_string_literal: true

class OrganizationOnboarding < ApplicationRecord
  enum :status, { pending: "pending", completed: "completed", failed: "failed" }, default: "pending"

  has_many :invites, as: :invitable, class_name: "OrganizationInvite", dependent: :destroy
  has_many :users, through: :invites
  belongs_to :organization, optional: true, foreign_key: :onboarded_organization_id, inverse_of: :organization_onboarding
  belongs_to :created_by, class_name: "User", inverse_of: :organization_onboardings

  accepts_nested_attributes_for :invites

  validates :organization_handle, presence: true,
    uniqueness: { case_sensitive: false },
    length: { within: 2..40 },
    format: { with: Patterns::ORGANIZATION_HANDLE_PATTERN }

  validates :organization_name, presence: true, length: { within: 2..255 }

  with_options if: :completed? do
    validates :onboarded_at, presence: true
  end

  with_options if: :failed? do
    validates :error, presence: true
  end

  before_validation :remove_invalid_invites

  validate :organization_handle_reservable
  validate :organization_handle_available
  validate :created_by_gem_ownerships
  validates :organization_name, :organization_handle, presence: true

  before_save :sync_invites, if: :rubygems_changed?

  def onboard!
    raise StandardError, "onboard has already been completed" if completed?

    transaction do
      onboarded_organization = create_organization!
      owner_membership = onboarded_organization.memberships.find { it.user_id == created_by.id }
      onboarded_organization.add_to_default_teams!(owner_membership, actor: created_by)
      onboard_rubygems!(onboarded_organization)

      update!(
        onboarded_at: Time.zone.now,
        status: :completed,
        onboarded_organization_id: onboarded_organization.id
      )

      remove_ownerships_for_joining_members
      demote_outside_contributors_to_maintainer
      email_onboarded_users(onboarded_organization)
    end
  rescue ActiveRecord::ActiveRecordError => e
    self.status = :failed
    self.error = e.message
    save(validate: false)

    raise e
  end

  def available_rubygems
    return Rubygem.none if created_by.blank?
    created_by.rubygems.where(organization_id: nil).order(:name)
  end

  def selected_rubygems
    Rubygem.where(id: rubygems).all
  end

  def approved_invites
    invites.includes(:user).select { |invite| invite.user.present? && invite.role.present? }
  end

  def rubygems=(value)
    super(Rubygem.where(id: value.compact_blank, organization_id: nil).pluck(:id))
  end

  private

  def users_for_selected_gems
    return User.none if available_rubygems.blank? || created_by.blank?
    User
      .joins(:ownerships)
      .where(ownerships: { rubygem_id: selected_rubygems.pluck(:id) })
      .where.not(ownerships: { user_id: created_by })
      .order(Arel.sql("COUNT (ownerships.id) DESC"))
      .group(users: [:id])
  end

  def sync_invites
    existing_invites = invites.index_by(&:user_id)
    self.invites = users_for_selected_gems.map { existing_invites[it.id] || OrganizationInvite.new(user: it) }
  end

  def remove_invalid_invites
    self.invites = invites.select(&:valid?)
  end

  def create_organization!
    memberships = invites.filter_map { it.to_membership(actor: created_by) }
    memberships << build_owner

    Organization.create!(
      name: organization_name,
      handle: organization_handle,
      memberships: memberships
    )
  end

  def onboard_rubygems!(onboarded_organization)
    onboarding_gems = Rubygem.where(id: rubygems).all
    onboarding_gems.each do |rubygem|
      rubygem.update!(organization_id: onboarded_organization.id)
    end
  end

  def build_owner
    Membership.build(
      user: created_by,
      role: :owner,
      confirmed_at: Time.zone.now
    )
  end

  def remove_ownerships_for_joining_members
    onboarded_users = invites.reject { it.role.nil? || it.outside_contributor? }.map(&:user)
    onboarded_users << created_by

    Ownership.includes(:rubygem, :user, api_key_rubygem_scopes: :api_key).where(user: onboarded_users, rubygem: selected_rubygems).destroy_all
  end

  def demote_outside_contributors_to_maintainer
    outside_contributors = invites.select(&:outside_contributor?).map(&:user)

    Ownership.includes(:rubygem, :user, api_key_rubygem_scopes: :api_key)
      .where(user: outside_contributors, rubygem: selected_rubygems)
      .update_all(role: :maintainer)
  end

  def organization_handle_reservable
    return if organization_handle.blank?

    return unless Organization::Handle.reserved?(organization_handle)
    errors.add(:organization_handle, "is reserved and cannot be used")
  end

  def organization_handle_available
    return if organization_handle.blank?

    # Exclude the organization this onboarding just created: #onboard! calls save and re-runs the validations
    organizations = Organization.where("lower(handle) = lower(?)", organization_handle)
    organizations = organizations.where.not(id: onboarded_organization_id) if onboarded_organization_id.present?

    taken = organizations.any? || User.where("lower(handle) = lower(?)", organization_handle).any?

    errors.add(:organization_handle, "has already been taken") if taken
  end

  def created_by_gem_ownerships
    return if created_by.blank? || rubygems.blank?

    ownerships = Ownership.confirmed.where(user: created_by, rubygem: rubygems).index_by(&:rubygem_id)

    selected_rubygems.reject { ownerships[it.id].present? && ownerships[it.id].owner? }.each do |rubygem|
      errors.add(:created_by, "must be an owner of the #{rubygem.name} gem")
    end
  end

  def email_onboarded_users(organization)
    organization.memberships_including_unconfirmed.each do |membership|
      next if membership.user == created_by
      OrganizationMailer.user_invited(membership).deliver_later
    end
  end
end
