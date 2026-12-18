# frozen_string_literal: true

class StagedPublishingController < ApplicationController
  include SessionVerifiable

  before_action :find_rubygem
  verify_session_before only: %i[show update]

  rescue_from(Pundit::NotAuthorizedError) do |e|
    redirect_to rubygem_path(@rubygem.slug), alert: e.policy.error
  end

  def show
    authorize @rubygem, :show_staged_publishing?
    @staged_versions = @rubygem.versions.staged.by_created_at.to_a
  end

  def update
    authorize @rubygem, :manage_staged_publishing?

    enabling = ActiveModel::Type::Boolean.new.cast(params.expect(:enabled))
    if enabling
      unless FeatureFlag.enabled?(FeatureFlag::STAGED_PUBLISHING)
        redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t(".unavailable")
        return
      end
      unless @rubygem.previously_published?
        redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t(".never_published")
        return
      end
    end

    @rubygem.transaction do
      @rubygem.lock_version_writes!
      @rubygem.update!(staged_publishing: enabling)
    end
    redirect_to rubygem_staged_publishing_path(@rubygem.slug),
                notice: enabling ? t(".enabled") : t(".disabled")
  end

  private

  def verify_session_redirect_path
    rubygem_staged_publishing_path(params[:rubygem_id])
  end
end
