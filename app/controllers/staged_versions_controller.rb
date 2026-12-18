# frozen_string_literal: true

class StagedVersionsController < ApplicationController
  include SessionVerifiable

  before_action :find_rubygem
  before_action :find_staged_version
  verify_session_before only: %i[show approve cancel reject]

  rescue_from(Pundit::NotAuthorizedError) do |e|
    redirect_to rubygem_path(@rubygem.slug), alert: e.policy.error
  end

  def show
    authorize @rubygem, :show_staged_publishing?

    body = RubygemFs.instance.get(@version.staged_gem_storage_key)
    if body.nil?
      redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t("staged_versions.missing")
      return
    end

    send_data body, type: "application/octet-stream", disposition: "attachment", filename: @version.gem_file_name
  end

  def approve
    authorize @rubygem, :manage_staged_publishing?
    publish_staged_version
  end

  def reject
    discard_staged_version("rejected")
  end

  def cancel
    discard_staged_version("cancelled")
  end

  private

  def discard_staged_version(past_tense)
    authorize @rubygem, :manage_staged_publishing?

    if @version.discard_staged!
      redirect_to rubygem_staged_publishing_path(@rubygem.slug),
                  notice: t("staged_versions.discarded", version: @version.to_title, action: past_tense)
    else
      redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t("staged_versions.not_staged")
    end
  end

  def publish_staged_version
    case @version.publish_staged!
    when :published
      @version.after_staged_publish!
      redirect_to rubygem_path(@rubygem.slug), notice: t("staged_versions.published", version: @version.to_title)
    when :mismatch
      redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t("staged_versions.mismatch")
    when :failed
      redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t("staged_versions.failed")
    else
      redirect_to rubygem_staged_publishing_path(@rubygem.slug), alert: t("staged_versions.not_staged")
    end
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
end
