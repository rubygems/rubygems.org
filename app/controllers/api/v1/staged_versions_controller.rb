# frozen_string_literal: true

class Api::V1::StagedVersionsController < Api::BaseController
  before_action :authenticate_with_api_key
  before_action :find_rubygem
  before_action :verify_ownership
  before_action :find_staged_version
  before_action :verify_with_otp
  before_action :refuse_uploader, only: %i[approve reject]

  def show
    authorize @rubygem, :download_staged_version?

    body = RubygemFs.instance.get(@version.staged_gem_storage_key)
    if body.nil?
      render plain: "This staged version could not be found.", status: :not_found
      return
    end

    deny_shared_cache
    send_data body, type: "application/octet-stream", disposition: "attachment", filename: @version.gem_file_name
  end

  def approve
    authorize @rubygem, :approve_staged_version?

    publish = StagedPublish::Publish.new(@version)
    publish.call
    render plain: publish.message, status: publish.code
  end

  def reject
    authorize @rubygem, :approve_staged_version?

    discard = StagedPublish::Discard.new(@version)
    discard.call
    render plain: discard.message, status: discard.code
  end

  private

  def verify_ownership
    return if @rubygem.owned_by?(@api_key.user)

    render_forbidden ownership_forbidden_message
  end

  def ownership_forbidden_message
    case action_name
    when "show" then "You do not have permission to download this staged version."
    when "approve" then "You do not have permission to publish this staged version."
    else "You do not have permission to reject this staged version."
    end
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

  def refuse_uploader
    return unless @version.pusher_api_key_id == @api_key.id

    render_forbidden "The API key that uploaded a staged version cannot #{action_name} it."
  end
end
