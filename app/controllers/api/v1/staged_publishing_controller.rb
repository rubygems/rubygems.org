# frozen_string_literal: true

class Api::V1::StagedPublishingController < Api::BaseController
  before_action :authenticate_with_api_key
  before_action :find_rubygem
  before_action :verify_ownership
  before_action :verify_with_otp

  def update
    authorize @rubygem, :update_staged_publishing?

    enabling = ActiveModel::Type::Boolean.new.cast(params.expect(:enabled))
    if enabling
      unless FeatureFlag.enabled?(FeatureFlag::STAGED_PUBLISHING)
        render plain: "Staged publishing is not available.", status: :forbidden
        return
      end
      unless @rubygem.previously_published?
        render plain: "Staged publishing can be enabled only for a gem that has already been published.",
               status: :unprocessable_content
        return
      end
    elsif @api_key.scopes.include?(:push_rubygem)
      render_forbidden "An API key that can push gems cannot disable staged publishing."
      return
    end

    @rubygem.transaction do
      @rubygem.lock_version_writes!
      @rubygem.update!(staged_publishing: enabling)
    end
    render plain: enabling ? "Staged publishing is enabled." : "Staged publishing is disabled."
  end

  private

  def verify_ownership
    return if @rubygem.owned_by?(@api_key.user)

    render_forbidden "You do not have permission to change staged publishing for this gem."
  end
end
