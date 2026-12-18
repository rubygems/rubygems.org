# frozen_string_literal: true

class ExpireStagedVersionsJob < ApplicationJob
  def perform
    cutoff = Version::STAGED_EXPIRY.ago
    Version.staged.where(created_at: ..cutoff).includes(:rubygem).find_each(&:discard_staged!)
  end
end
