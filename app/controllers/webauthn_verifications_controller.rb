# frozen_string_literal: true

# This controller is for the user interface Webauthn challenge after a user follows a link generated
# by the APIv1 WebauthnVerificationsController (controllers/api/v1/webauthn_verifications_controller).
class WebauthnVerificationsController < ApplicationController
  include WebauthnVerifiable

  before_action :disable_cache
  before_action :set_verification_status_session, only: :authenticate
  before_action :set_verification, :set_user, except: %i[successful_verification failed_verification unreachable_client]
  before_action :check_show_verification_status, only: %i[successful_verification failed_verification unreachable_client]

  def prompt
    port = params[:port]
    return redirect_to root_path, alert: t(".no_port") unless port
    return redirect_to root_path, alert: t(".invalid_port") unless valid_port?(port)
    return redirect_to root_path, alert: t(".no_webauthn_devices") if @user.webauthn_credentials.blank?

    setup_webauthn_authentication(form_url: authenticate_webauthn_verification_path, session_options: { "port" => port })
  end

  def authenticate
    port = session.dig(:webauthn_authentication, "port")

    unless port
      redirect_to root_path, alert: t(".no_port")
      return
    end
    return redirect_to root_path, alert: t("webauthn_verifications.prompt.invalid_port") unless valid_port?(port)

    return render plain: @webauthn_error, status: :unauthorized unless webauthn_credential_verified?

    @verification.generate_otp
    @verification.expire_path_token

    return render plain: "success" if browser.safari?
    callback_url = URI::HTTP.build(host: "localhost", port: port.to_i, query: { code: @verification.otp }.to_query).to_s
    return render json: { callback_url: } if request.accepts.include?(Mime[:json])
    redirect_to(callback_url, allow_other_host: true)
  end

  def failed_verification
    @message = params.permit(:error).fetch(:error, "")
    logger.info("WebAuthn Verification failed", error: @message)
  end

  def unreachable_client
    logger.info("WebAuthn Verification succeeded but the browser could not confirm that the client received it")
  end

  private

  def valid_port?(port)
    port.is_a?(String) && port.match?(/\A[1-9]\d{0,4}\z/) && port.to_i <= 65_535
  end

  def set_verification_status_session
    session[:show_webauthn_status] = true
  end

  def set_verification
    @verification = WebauthnVerification.find_by(path_token: webauthn_token_param)

    render_not_found and return unless @verification
    render_expired if @verification.path_token_expired?
  end

  def set_user
    @user = @verification.user
  end

  def check_show_verification_status
    render_not_found unless session.delete(:show_webauthn_status)
  end

  def webauthn_token_param
    params.expect(:webauthn_token)
  end

  def render_expired
    respond_to do |format|
      format.html { redirect_to root_path, alert: t("webauthn_verifications.expired_or_already_used") }
      format.text { render plain: t("webauthn_verifications.expired_or_already_used"), status: :unauthorized }
    end
  end
end
