# frozen_string_literal: true

class StagedVersionsController < ApplicationController
  include SessionVerifiable

  before_action :find_rubygem
  verify_session_before only: %i[show approve reject]
  before_action :authorize_staged_publishing
  before_action :verify_mfa_requirement
  before_action :find_staged_version

  rescue_from(Pundit::NotAuthorizedError) do |e|
    redirect_to rubygem_path(@rubygem.slug), alert: e.policy.error
  end

  def show
    body = RubygemFs.instance.get(@version.staged_gem_storage_key)
    if body.nil?
      redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t("staged_versions.missing")
      return
    end

    send_data body, type: "application/octet-stream", disposition: "attachment", filename: @version.gem_file_name
  end

  def approve
    publish = StagedPublish::Publish.new(@version)
    if publish.call
      redirect_to rubygem_path(@rubygem.slug), notice: publish.message
    else
      redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: publish.message
    end
  end

  def reject
    discard = StagedPublish::Discard.new(@version)
    if discard.call
      redirect_to rubygem_staged_publishing_path(@rubygem.slug), notice: discard.message
    else
      redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: discard.message
    end
  end

  private

  def authorize_staged_publishing
    authorize @rubygem, :manage_staged_publishing?
  end

  def find_staged_version
    number = params.expect(:number)
    platform = params.permit(:platform)[:platform]
    ruby_abi = params.permit(:ruby_abi)[:ruby_abi].presence
    @version = @rubygem.find_version!(number:, platform:, ruby_abi:)
    return if @version.staged?

    redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t("staged_versions.not_staged")
  rescue ActiveRecord::RecordNotFound
    redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t("staged_versions.missing_version", number:)
  end

  def verify_session_redirect_path
    rubygem_staged_publishing_path(params[:rubygem_id])
  end

  def verify_mfa_requirement
    return if @rubygem.mfa_requirement_satisfied_for?(current_user)

    redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t("staged_publishing.mfa_required")
  end
end
