# frozen_string_literal: true

class TeamGemResponsibility < ApplicationRecord
  belongs_to :organization_team
  belongs_to :rubygem

  validates :rubygem_id, uniqueness: { scope: :organization_team_id }
  validate :rubygem_in_team_organization

  private

  def rubygem_in_team_organization
    return if organization_team.blank? || rubygem.blank?
    return if rubygem.organization_id.present? && rubygem.organization_id == organization_team.organization_id

    errors.add(:rubygem, "must belong to the team's organization")
  end
end
