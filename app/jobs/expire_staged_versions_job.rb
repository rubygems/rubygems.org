# frozen_string_literal: true

class ExpireStagedVersionsJob < ApplicationJob
  def perform
    cutoff = Version::STAGED_EXPIRY.ago
    Version.staged.where(created_at: ..cutoff).includes(:rubygem).find_each do |version|
      discard_expired(version)
    end
  end

  private

  def discard_expired(version)
    StagedPublish::Discard.new(version).call
  rescue ActiveRecord::RecordNotFound
    nil
  rescue StandardError => e
    Rails.error.report(e, handled: true)
  end
end
