# frozen_string_literal: true

class Rack::Attack
  include SemanticLogger::Loggable

  REQUEST_LIMIT = 100
  SIGNUP_LIMIT = 300
  EXP_BASE_REQUEST_LIMIT = 300
  PUSH_LIMIT = 400
  REQUEST_LIMIT_PER_EMAIL = 10
  LIMIT_PERIOD = 10.minutes
  SIGNUP_LIMIT_PERIOD = 1.minute
  PUSH_LIMIT_PERIOD = 60.minutes
  EXP_BASE_LIMIT_PERIOD = 300.seconds
  EXP_BACKOFF_LEVELS = [1, 2].freeze
  PUSH_EXP_THROTTLE_KEY = "api/exp/push/ip"
  PUSH_THROTTLE_PER_USER_KEY = "api/exp/push/user"

  ### Prevent Brute-Force Login Attacks ###

  # The most common brute-force login attack is a brute-force password
  # attack where an attacker simply tries a large number of emails and
  # passwords to see if any credentials match.
  #
  # Another common method of attack is to use a swarm of computers with
  # different IPs to try brute-forcing a password for a specific account.

  ############################# rate limit per ip ############################
  # Throttle POST requests to /login by IP address
  #
  # Key: "rack::attack:#{Time.now.to_i/:period}:logins/ip:#{req.ip}"

  protected_ui_actions = [
    { controller: "sessions",             action: "create" },
    { controller: "passwords",            action: "edit" },
    { controller: "sessions",             action: "authenticate" },
    { controller: "passwords",            action: "create" },
    { controller: "profiles",             action: "update" },
    { controller: "profiles",             action: "destroy" },
    { controller: "email_confirmations",  action: "create" },
    { controller: "reverse_dependencies", action: "index" }
  ]

  otp_create_action        = { controller: "sessions", action: "otp_create" }
  mfa_password_edit_action = { controller: "passwords", action: "otp_edit" }
  email_confirmation_mfa_actions = [
    { controller: "email_confirmations", action: "confirm" },
    { controller: "email_confirmations", action: "otp_update" },
    { controller: "email_confirmations", action: "webauthn_update" }
  ]

  protected_ui_mfa_actions = [
    { controller: "totps", action: "create" },
    { controller: "totps", action: "destroy" },
    { controller: "multifactor_auths", action: "update" },
    otp_create_action,
    mfa_password_edit_action
  ] + email_confirmation_mfa_actions

  protected_api_key_actions = [
    { controller: "api/v1/api_keys", action: "show" },
    { controller: "api/v1/api_keys", action: "create" },
    { controller: "api/v1/api_keys", action: "update" },

    # not technically API key, but these actions also use authenticate_or_request_with_http_basic
    # and we don't want to make it easy to guess user passwords (or figure out who has mfa enabled...)
    { controller: "api/v1/profiles", action: "me" },
    { controller: "api/v1/webauthn_verifications", action: "create" }
  ]

  webauthn_status_action = { controller: "api/v1/webauthn_verifications", action: "status" }
  protected_basic_auth_actions = protected_api_key_actions + [webauthn_status_action]

  protected_api_mfa_actions = [
    { controller: "api/v1/deletions", action: "create" },
    { controller: "api/v1/owners",    action: "create" },
    { controller: "api/v1/owners",    action: "destroy" }
  ] + protected_api_key_actions

  protected_ui_owners_actions = [
    { controller: "owners", action: "resend_confirmation" },
    { controller: "owners", action: "create" },
    { controller: "owners", action: "destroy" }
  ]

  protected_password_actions = [
    { controller: "profiles", action: "update" },
    { controller: "profiles", action: "destroy" },
    { controller: "sessions", action: "authenticate" }
  ]

  def self.protected_route?(protected_actions, path, method)
    route_params = Rails.application.routes.recognize_path(path, method: method)
    protected_actions.any? { |hash| hash[:controller] == route_params[:controller] && hash[:action] == route_params[:action] }
  rescue ActionController::RoutingError
    false
  end

  def self.api_hashed_key(req)
    key = req.get_header("HTTP_AUTHORIZATION") || ""
    return if key.blank?
    hashed_key = Digest::SHA256.hexdigest(key)
    ApiKey.find_by_hashed_key(hashed_key)
  end

  def self.api_key_owner_id(req)
    api_key = api_hashed_key(req)
    return unless api_key

    URI::GID.build(app: GlobalID.app,
                   model_name: api_key.association(:owner).klass.name, model_id: api_key.owner_id).to_s
  end

  # email of the user signed in via the (signed) clearance remember_token cookie, or nil
  def self.remember_token_user_email(req)
    action_dispatch_req = ActionDispatch::Request.new(req.env)
    User.find_by_remember_token(action_dispatch_req.cookie_jar.signed["remember_token"])&.email.presence
  end

  safelist("assets path") do |req|
    req.path.starts_with?("/assets") && req.request_method == "GET"
  end

  throttle("clearance/ip", limit: REQUEST_LIMIT, period: LIMIT_PERIOD) do |req|
    req.ip if protected_route?(protected_ui_actions, req.path, req.request_method)
  end

  protected_signup_action = [controller: "users", action: "create"]

  throttle("signups/global", limit: SIGNUP_LIMIT, period: SIGNUP_LIMIT_PERIOD) do |req|
    "global" if protected_route?(protected_signup_action, req.path, req.request_method)
  end

  # 300 req in 300 seconds
  # 600 req in 90000 seconds (25 hours)
  EXP_BACKOFF_LEVELS.each do |level|
    throttle("clearance/ip/#{level}", limit: EXP_BASE_REQUEST_LIMIT * level, period: (EXP_BASE_LIMIT_PERIOD**level).seconds) do |req|
      req.ip if protected_route?(protected_ui_mfa_actions, req.path, req.request_method)
    end

    throttle("api/ip/#{level}", limit: EXP_BASE_REQUEST_LIMIT * level, period: (EXP_BASE_LIMIT_PERIOD**level).seconds) do |req|
      req.ip if protected_route?(protected_api_mfa_actions, req.path, req.request_method)
    end

    ########################### rate limit per user ###########################
    throttle("clearance/user/#{level}", limit: EXP_BASE_REQUEST_LIMIT * level, period: (EXP_BASE_LIMIT_PERIOD**level).seconds) do |req|
      if protected_route?(protected_ui_mfa_actions, req.path, req.request_method)
        action_dispatch_req = ActionDispatch::Request.new(req.env)

        # otp_create doesn't have remember_token set. use session[:mfa_user]
        if protected_route?([otp_create_action], req.path, req.request_method)
          action_dispatch_req.session.fetch("mfa_user", "").presence
        # password#otp_edit has the reset user bound to the session
        elsif protected_route?([mfa_password_edit_action], req.path, req.request_method)
          action_dispatch_req.session.fetch("password_reset_user", "").presence
        # email confirmation binds the user being confirmed to the session
        elsif protected_route?(email_confirmation_mfa_actions, req.path, req.request_method)
          action_dispatch_req.session.fetch("email_confirmation_user", "").presence
        else
          remember_token_user_email(req)
        end
      end
    end

    ########################### rate limit per api key ###########################
    throttle("api/key/#{level}", limit: EXP_BASE_REQUEST_LIMIT * level, period: (EXP_BASE_LIMIT_PERIOD**level).seconds) do |req|
      api_key_owner_id(req) if protected_route?(protected_api_mfa_actions, req.path, req.request_method)
    end
  end

  throttle("owners/ip", limit: REQUEST_LIMIT, period: LIMIT_PERIOD) do |req|
    req.ip if protected_route?(protected_ui_owners_actions, req.path, req.request_method)
  end

  protected_push_action = [controller: "api/v1/rubygems", action: "create"]

  EXP_BACKOFF_LEVELS.each do |level|
    throttle("#{PUSH_EXP_THROTTLE_KEY}/#{level}", limit: EXP_BASE_REQUEST_LIMIT * level, period: (EXP_BASE_LIMIT_PERIOD**level).seconds) do |req|
      req.ip if protected_route?(protected_push_action, req.path, req.request_method)
    end

    throttle("#{PUSH_THROTTLE_PER_USER_KEY}/#{level}", limit: EXP_BASE_REQUEST_LIMIT * level, period: (EXP_BASE_LIMIT_PERIOD**level).seconds) do |req|
      api_key_owner_id(req) if protected_route?(protected_push_action, req.path, req.request_method)
    end
  end

  throttle("api/push/ip", limit: PUSH_LIMIT, period: PUSH_LIMIT_PERIOD) do |req|
    req.ip if protected_route?(protected_push_action, req.path, req.request_method)
  end

  # Throttle yank requests
  YANK_LIMIT = 10
  protected_yank_action = [controller: "api/v1/deletions", action: "create"]

  throttle("yank/ip", limit: YANK_LIMIT, period: LIMIT_PERIOD) do |req|
    req.ip if protected_route?(protected_yank_action, req.path, req.request_method)
  end

  # Throttle web hook test-fire requests (sends an outbound HTTP request to a user-supplied URL)
  WEBHOOK_FIRE_LIMIT = 10
  protected_webhook_fire_action = [controller: "api/v1/web_hooks", action: "fire"]

  throttle("webhook_fire/ip", limit: WEBHOOK_FIRE_LIMIT, period: LIMIT_PERIOD) do |req|
    req.ip if protected_route?(protected_webhook_fire_action, req.path, req.request_method)
  end

  throttle("webhook_fire/api_key", limit: WEBHOOK_FIRE_LIMIT, period: LIMIT_PERIOD) do |req|
    api_key_owner_id(req) if protected_route?(protected_webhook_fire_action, req.path, req.request_method)
  end

  # Throttle organization domain create/verify (verify enqueues a background DNS check)
  ORG_DOMAIN_LIMIT = 20
  protected_org_domain_actions = [
    { controller: "organizations/domains", action: "create" },
    { controller: "organizations/domains", action: "verify" }
  ]

  throttle("org_domains/ip", limit: ORG_DOMAIN_LIMIT, period: LIMIT_PERIOD) do |req|
    req.ip if protected_route?(protected_org_domain_actions, req.path, req.request_method)
  end

  throttle("org_domains/user", limit: ORG_DOMAIN_LIMIT, period: LIMIT_PERIOD) do |req|
    remember_token_user_email(req) if protected_route?(protected_org_domain_actions, req.path, req.request_method)
  end

  ############################# rate limit per handle ############################
  # Throttle POST requests to /login by email param
  #
  # Key: "rack::attack:#{Time.now.to_i/:period}:logins/email:#{req.email}"
  #
  # Note: This creates a problem where a malicious user could intentionally
  # throttle logins for another user and force their login requests to be
  # denied, but that's not very common and shouldn't happen to you. (Knock
  # on wood!)
  protected_sessions_action = [controller: "sessions", action: "create"]

  throttle("logins/handle", limit: REQUEST_LIMIT, period: LIMIT_PERIOD) do |req|
    protected_route = protected_route?(protected_sessions_action, req.path, req.request_method)
    User.normalize_email(req.params['session']['who']).presence if protected_route && req.params['session']
  end

  throttle("api_key/basic_auth", limit: REQUEST_LIMIT, period: LIMIT_PERIOD) do |req|
    if protected_route?(protected_basic_auth_actions, req.path, req.request_method)
      action_dispatch_req = ActionDispatch::Request.new(req.env)
      who = ActionController::HttpAuthentication::Basic.user_name_and_password(action_dispatch_req).first
      User.normalize_email(who).presence
    end
  end

  throttle("webauthn_status/ip", limit: REQUEST_LIMIT, period: LIMIT_PERIOD) do |req|
    if protected_route?([webauthn_status_action], req.path, req.request_method) &&
        ActionController::HttpAuthentication::Basic.has_basic_credentials?(ActionDispatch::Request.new(req.env))
      req.ip
    end
  end

  throttle("password/user", limit: REQUEST_LIMIT, period: LIMIT_PERIOD) do |req|
    remember_token_user_email(req) if protected_route?(protected_password_actions, req.path, req.request_method)
  end

  ############################# rate limit per email ############################
  protected_passwords_action = [controller: "passwords", action: "create"]

  throttle("password/email", limit: REQUEST_LIMIT_PER_EMAIL, period: LIMIT_PERIOD) do |req|
    if protected_route?(protected_passwords_action, req.path, req.request_method) && req.params['password']
      User.normalize_email(req.params['password']['email']).presence
    end
  end

  protected_confirmation_action = [
    { controller: "email_confirmations", action: "create" },
    { controller: "email_confirmations", action: "unconfirmed" }
  ]

  # profiles#update sends the same confirmation mails when it is given a new user[unconfirmed_email]
  protected_email_change_action = [controller: "profiles", action: "update"]

  throttle("email_confirmations/email", limit: REQUEST_LIMIT_PER_EMAIL, period: LIMIT_PERIOD) do |req|
    if protected_route?(protected_confirmation_action, req.path, req.request_method)
      if req.params['email_confirmation']
        User.normalize_email(req.params['email_confirmation']['email']).presence
      else
        remember_token_user_email(req)
      end
    elsif protected_route?(protected_email_change_action, req.path, req.request_method)
      unconfirmed_email = req.params["user"].is_a?(Hash) && req.params["user"]["unconfirmed_email"].presence
      if unconfirmed_email
        email = remember_token_user_email(req)
        # like ProfilesController#params_user, resubmitting the current email is not an email change
        email if email != unconfirmed_email
      end
    end
  end

  throttle("owners/email", limit: REQUEST_LIMIT_PER_EMAIL, period: LIMIT_PERIOD) do |req|
    remember_token_user_email(req) if protected_route?(protected_ui_owners_actions, req.path, req.request_method)
  end

  ### Custom Throttle Response ###

  # By default, Rack::Attack returns an HTTP 429 for throttled responses,
  # which is just fine.
  #
  # If you want to return 503 so that the attacker might be fooled into
  # believing that they've successfully broken your app (or you just want to
  # customize the response), then uncomment these lines.
  # self.throttled_response = lambda do |_env|
  #   [503, {}, ['Service Temporarily Unavailable']]
  # end

  ### Logging ###

  ActiveSupport::Notifications.subscribe('throttle.rack_attack') do |_name, _start, _finish, _request_id, payload|
    request = payload[:request]

    method = request.env["REQUEST_METHOD"]

    event = {
      timestamp: ::Time.now.utc,
      env: Rails.env,
      message: "[429] #{method} #{request.env['REQUEST_PATH']}",
      http: {
        request_id: request.env["action_dispatch.request_id"],
        method: method,
        status_code: 429,
        useragent: request.user_agent,
        url: request.base_url + request.path
      },
      throttle: {
        matched: request.env["rack.attack.matched"],
        discriminator: request.env["rack.attack.match_discriminator"],
        match_data: request.env["rack.attack.match_data"]
      },
      network: {
        client: {
          ip: request.ip.to_s
        }
      }
    }
    Rack::Attack.logger.info 'Rack::Attack Throttling', event.to_json
  end

  self.throttled_response_retry_after_header = true
end
