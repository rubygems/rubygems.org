# frozen_string_literal: true

class RubygemPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
  end

  ABANDONED_RELEASE_AGE = 1.year
  ABANDONED_DOWNLOADS_MAX = 10_000

  alias rubygem record
  delegate :organization, to: :rubygem

  def create?
    user.present?
  end

  def configure_oidc?
    rubygem_owned_by_with_role?(user, minimum_required_role: :owner, minimum_required_org_role: :admin)
  end

  def configure_trusted_publishers?
    rubygem_owned_by_with_role?(user, minimum_required_role: :owner, minimum_required_org_role: :admin)
  end

  def show_events?
    rubygem_owned_by?(user)
  end

  def show_unconfirmed_ownerships?
    rubygem_owned_by?(user)
  end

  def add_owner?
    rubygem_owned_by_with_role?(user, minimum_required_role: :owner)
  end

  def update_owner?
    rubygem_owned_by_with_role?(user, minimum_required_role: :owner)
  end

  def remove_owner?
    rubygem_owned_by_with_role?(user, minimum_required_role: :owner)
  end

  def transfer_gem?
    rubygem_owned_by_with_role?(user, minimum_required_role: :owner)
  end

  def show_staged_publishing?
    rubygem_owned_by?(user)
  end
  alias manage_staged_publishing? show_staged_publishing?
end
