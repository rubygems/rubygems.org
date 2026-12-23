# frozen_string_literal: true

class Api::V1::StagedVersionsController < Api::BaseController
  before_action :authenticate_with_api_key
  before_action :find_rubygem
  before_action :authorize_staged_access
  before_action :find_staged_version

  def show
    return unless fresh_otp?

    body = staged_publish.gem_body
    if body.nil?
      render plain: staged_publish.message, status: staged_publish.code
      return
    end

    deny_shared_cache
    send_data body, type: "application/octet-stream", disposition: "attachment", filename: @version.gem_file_name
  end

  def approve
    return unless authorized_staged_action?("publish")

    staged_publish.publish
    render plain: staged_publish.message, status: staged_publish.code
  end

  def reject
    discard_staged_version("reject", "rejected")
  end

  def cancel
    discard_staged_version("cancel", "canceled")
  end

  private

  def discard_staged_version(verb, action)
    return unless authorized_staged_action?(verb)

    staged_publish.discard(action)
    render plain: staged_publish.message, status: staged_publish.code
  end

  def authorized_staged_action?(verb)
    return false unless fresh_otp?
    return false unless different_uploader?(verb)

    true
  end

  def staged_publish
    @staged_publish ||= StagedPublish.new(@version)
  end

  def authorize_staged_access
    if action_name == "show"
      authorize @rubygem, :download_staged_version?
      gem_owner?("You do not have permission to download this staged version.")
    else
      authorize @rubygem, :approve_staged_version?
      gem_owner?("You do not have permission to #{staged_action_verb} this staged version.")
    end

    nil
  end

  def staged_action_verb
    action_name == "approve" ? "publish" : action_name
  end

  def find_staged_version
    number = params.expect(:number)
    platform = params.permit(:platform)[:platform]
    ruby_abi = params.permit(:ruby_abi)[:ruby_abi].presence
    @version = @rubygem.find_version!(number:, platform:, ruby_abi:)
    return if @version.staged?

    render plain: "This version is not staged.", status: :not_found
  rescue ActiveRecord::RecordNotFound
    render plain: "The version #{number} does not exist.", status: :not_found
  end

  def gem_owner?(message)
    return true if @rubygem.owned_by?(@api_key.user)

    render_forbidden message
    false
  end

  def different_uploader?(verb)
    return true unless @version.pusher_api_key_id == @api_key.id

    render_forbidden "The API key that uploaded a staged version cannot #{verb} it."
    false
  end
end
