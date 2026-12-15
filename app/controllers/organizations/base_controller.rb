# frozen_string_literal: true

class Organizations::BaseController < ApplicationController
  class MfaRequiredError < StandardError
    attr_reader :redirect_path, :message_key

    def initialize(redirect_path:, message_key:)
      @redirect_path = redirect_path
      @message_key = message_key
      super("Organization requires MFA")
    end
  end

  before_action :redirect_to_signin, unless: :signed_in?
  before_action :redirect_to_new_mfa, if: :mfa_required_not_yet_enabled?
  before_action :redirect_to_settings_strong_mfa_required, if: :mfa_required_weak_level_enabled?
  before_action :find_organization

  rescue_from MfaRequiredError do |error|
    redirect_to error.redirect_path, alert_html: t(error.message_key, settings_path: edit_settings_path)
  end

  layout "subject"

  private

  def find_organization
    @organization = Organization.find_by_handle!(params[:organization_id])
  end

  def verify_mfa_requirement!(redirect_path:, message_key:)
    return unless @organization.mfa_required?
    return if current_user.mfa_enabled?

    raise MfaRequiredError.new(redirect_path:, message_key:)
  end
end
