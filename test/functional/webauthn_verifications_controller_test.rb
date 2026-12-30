# frozen_string_literal: true

require "test_helper"

# Not to be confused with Api::V1::WebauthnVerificationsControllerTest. This is for the UI.

class WebauthnVerificationsControllerTest < ActionController::TestCase
  CLI_PAGE_ACCEPT = "application/json"

  context "#prompt" do
    context "when given an invalid webauthn token" do
      setup do
        @user = create(:user)
        get :prompt, params: { webauthn_token: "not_valid1234", port: 1 }
      end

      should "return a 404" do
        assert_response :not_found
      end
    end

    context "when the webauthn token has expired" do
      setup do
        @user = create(:user)
        @token = create(:webauthn_verification, user: @user, path_token_expires_at: 1.second.ago).path_token
        get :prompt, params: { webauthn_token: @token }
      end

      should respond_with :redirect
      should redirect_to("the homepage") { root_url }

      should "say the token is consumed or expired" do
        assert_equal "The token in the link you used has either expired or been used already.", flash[:alert]
      end
    end

    context "when given a valid webauthn token param" do
      setup do
        @user = create(:user)
        @token = create(:webauthn_verification, user: @user).path_token
      end

      context "with webauthn devices enabled" do
        setup do
          create(:webauthn_credential, user: @user)
          get :prompt, params: { webauthn_token: @token, port: 1 }
        end

        should respond_with :success

        should "not allow the challenge page to be cached" do
          assert_includes @response.headers["Cache-Control"], "no-store"
          # Unauthenticated flow, so the blanket guard doesn't fire — deny edge caching explicitly.
          assert_equal "max-age=0", @response.headers["Surrogate-Control"]
        end
        should "set webauthn authentication" do
          refute_nil session[:webauthn_authentication]["challenge"]
          assert_equal "1", session[:webauthn_authentication]["port"]
        end

        should "render the verification page" do
          assert page.has_content?("Authenticate with Security Device")
        end

        should "set the user" do
          assert page.has_content?(@user.name)
        end

        should "provide the verification button" do
          assert page.has_button?("Authenticate")
        end
      end

      context "when no port is given" do
        setup do
          create(:webauthn_credential, user: @user)
          get :prompt, params: { webauthn_token: @token }
        end

        should redirect_to("the homepage") { root_url }

        should "display error that no port was given" do
          assert_equal "No port provided. Please try again.", flash[:alert]
        end
      end

      context "when the port is not a valid local TCP port" do
        should "reject it without creating a challenge or altering the verification" do
          create(:webauthn_credential, user: @user)
          verification = @user.webauthn_verification
          original_expiry = verification.path_token_expires_at
          verification.update!(otp: nil, otp_expires_at: nil)

          ["3000@127.0.0.1:45671", "3000/path", "0", "65536", "3000?code=stolen", "03000", ["3000"]].each do |port|
            get :prompt, params: { webauthn_token: @token, port: }

            assert_redirected_to root_url
            assert_equal "Invalid port. Please try again.", flash[:alert]
            assert_nil session[:webauthn_authentication]
            assert_equal original_expiry, verification.reload.path_token_expires_at
            assert_nil verification.otp
          end
        end
      end

      context "when the port is at a valid boundary" do
        should "accept port 1 and port 65535" do
          create(:webauthn_credential, user: @user)

          [1, 65_535].each do |port|
            get :prompt, params: { webauthn_token: @token, port: }

            assert_response :success
            assert_equal port.to_s, session.dig(:webauthn_authentication, "port")
          end
        end
      end

      context "with no webauthn devices enabled" do
        setup do
          get :prompt, params: { webauthn_token: @token, port: 1 }
        end

        should respond_with :redirect
        should redirect_to("the homepage") { root_url }

        should "display error that user has no webauthn devices enabled" do
          assert_equal "You don't have any security devices enabled", flash[:alert]
        end
      end
    end
  end

  context "#authenticate" do
    setup do
      @user = create(:user)
      @webauthn_credential = create(:webauthn_credential, user: @user)
      @port = 1
      @verification_created_at = Time.utc(2023, 1, 1, 0, 0, 0)
      travel_to @verification_created_at do
        @verification = create(:webauthn_verification, user: @user, otp: nil, otp_expires_at: nil)
        @token = @verification.path_token
        get :prompt, params: { webauthn_token: @token, port: @port }
      end
    end

    context "when verifying the challenge" do
      setup do
        @challenge = session[:webauthn_authentication]["challenge"]
        @origin = WebAuthn.configuration.allowed_origins.first
        @rp_id = URI.parse(@origin).host
        @client = WebAuthn::FakeClient.new(@origin, encoding: false)
        WebauthnHelpers.create_credential(
          webauthn_credential: @webauthn_credential,
          client: @client
        )
        @generated_time = Time.utc(2023, 1, 1, 0, 0, 3)
        authenticate_request(time: @generated_time, accept: CLI_PAGE_ACCEPT)
        @verification.reload
      end

      should respond_with :success

      should "return the localhost callback URL with the port and verification code instead of redirecting" do
        assert_equal({ "callback_url" => "http://localhost:#{@port}?code=#{@verification.otp}" }, response.parsed_body)
      end

      should "set OTP with expiry" do
        assert_equal 16, @user.webauthn_verification.otp.length
        assert_equal @generated_time + 2.minutes, @user.webauthn_verification.otp_expires_at
      end

      should "expire the path token by setting its expiry to 1 second prior" do
        verification = WebauthnVerification.find_by!(path_token: @token)

        assert_equal Time.utc(2023, 1, 1, 0, 0, 2), verification.path_token_expires_at
      end

      should "set show_webauthn_status in session" do
        assert @controller.session[:show_webauthn_status]
      end
    end

    context "when verifying the challenge from a page that does not ask for JSON" do
      setup do
        @challenge = session[:webauthn_authentication]["challenge"]
        @origin = WebAuthn.configuration.allowed_origins.first
        @rp_id = URI.parse(@origin).host
        @client = WebAuthn::FakeClient.new(@origin, encoding: false)
        WebauthnHelpers.create_credential(
          webauthn_credential: @webauthn_credential,
          client: @client
        )
        authenticate_request
        @verification.reload
      end

      should "redirect to the localhost callback URL with the port and verification code" do
        assert_redirected_to "http://localhost:#{@port}?code=#{@verification.otp}"
      end

      should "set show_webauthn_status in session" do
        assert @controller.session[:show_webauthn_status]
      end
    end

    context "when verifying the challenge with safari" do
      setup do
        @challenge = session[:webauthn_authentication]["challenge"]
        @origin = WebAuthn.configuration.allowed_origins.first
        @rp_id = URI.parse(@origin).host
        @client = WebAuthn::FakeClient.new(@origin, encoding: false)
        WebauthnHelpers.create_credential(
          webauthn_credential: @webauthn_credential,
          client: @client
        )
        Browser::Unknown.any_instance.stubs(:safari?).returns true
        authenticate_request
      end

      should "render success" do
        assert_equal "success", response.body
      end

      should "set show_webauthn_status in session" do
        assert @controller.session[:show_webauthn_status]
      end
    end

    context "when not providing credentials" do
      setup do
        travel_to Time.utc(2023, 1, 1, 0, 0, 3) do
          post(
            :authenticate,
            params: {
              webauthn_token: @token
            },
            format: :json
          )
        end
        @verification.reload
      end

      should respond_with :unauthorized

      should "return error message" do
        assert_equal "Credentials required", response.body
      end

      should "not expire the path token" do
        verification = WebauthnVerification.find_by!(path_token: @token)

        assert_equal Time.utc(2023, 1, 1, 0, 2, 0), verification.path_token_expires_at
      end

      should "not generate OTP" do
        assert_nil @verification.otp
        assert_nil @verification.otp_expires_at
      end

      should "set show_webauthn_status in session" do
        assert @controller.session[:show_webauthn_status]
      end
    end

    context "when providing wrong credentials" do
      setup do
        @wrong_challenge = "16b8e11ea1b46abc64aea3ecdac1c418"
        @origin = WebAuthn.configuration.allowed_origins.first
        @rp_id = URI.parse(@origin).host
        @client = WebAuthn::FakeClient.new(@origin, encoding: false)
        WebauthnHelpers.create_credential(
          webauthn_credential: @webauthn_credential,
          client: @client
        )
        authenticate_request(challenge: @wrong_challenge)
        @verification.reload
      end

      should respond_with :unauthorized

      should "return error message" do
        assert_equal "WebAuthn::ChallengeVerificationError", response.body
      end

      should "not generate OTP" do
        assert_nil @verification.otp
        assert_nil @verification.otp_expires_at
      end

      should "set show_webauthn_status in session" do
        assert @controller.session[:show_webauthn_status]
      end
    end

    context "when given an invalid webauthn token" do
      setup do
        @wrong_webauthn_token = "pRpwn2mTH2D18t58"
        @challenge = session[:webauthn_authentication]["challenge"]
        @origin = WebAuthn.configuration.allowed_origins.first
        @rp_id = URI.parse(@origin).host
        @client = WebAuthn::FakeClient.new(@origin, encoding: false)
        WebauthnHelpers.create_credential(
          webauthn_credential: @webauthn_credential,
          client: @client
        )
        authenticate_request(token: @wrong_webauthn_token)
      end

      should respond_with :not_found

      should "say not found" do
        assert_equal "Not Found", response.body
      end

      should "set show_webauthn_status in session" do
        assert @controller.session[:show_webauthn_status]
      end
    end

    context "when the webauthn token has expired" do
      setup do
        @challenge = session[:webauthn_authentication]["challenge"]
        @origin = WebAuthn.configuration.allowed_origins.first
        @rp_id = URI.parse(@origin).host
        @client = WebAuthn::FakeClient.new(@origin, encoding: false)
        WebauthnHelpers.create_credential(
          webauthn_credential: @webauthn_credential,
          client: @client
        )
        authenticate_request(time: Time.utc(2023, 1, 1, 0, 3, 0))
      end

      should respond_with :unauthorized

      should "say the token is consumed or expired" do
        assert_equal "The token in the link you used has either expired or been used already.", response.body
      end

      should "set show_webauthn_status in session" do
        assert @controller.session[:show_webauthn_status]
      end
    end

    context "when the webauthn token has expired and the page asks for JSON" do
      setup do
        @challenge = session[:webauthn_authentication]["challenge"]
        @origin = WebAuthn.configuration.allowed_origins.first
        @rp_id = URI.parse(@origin).host
        @client = WebAuthn::FakeClient.new(@origin, encoding: false)
        WebauthnHelpers.create_credential(
          webauthn_credential: @webauthn_credential,
          client: @client
        )
        authenticate_request(time: Time.utc(2023, 1, 1, 0, 3, 0), accept: CLI_PAGE_ACCEPT)
      end

      should respond_with :unauthorized

      should "say the token is consumed or expired" do
        assert_equal "The token in the link you used has either expired or been used already.", response.body
      end
    end

    context "when no port is given" do
      setup do
        @challenge = session[:webauthn_authentication]["challenge"]
        session[:webauthn_authentication]["port"] = nil
        @origin = WebAuthn.configuration.allowed_origins.first
        @rp_id = URI.parse(@origin).host
        @client = WebAuthn::FakeClient.new(@origin, encoding: false)
        WebauthnHelpers.create_credential(
          webauthn_credential: @webauthn_credential,
          client: @client
        )
        authenticate_request
        @verification.reload
      end

      should redirect_to("the homepage") { root_url }

      should "display error that no port was given" do
        assert_equal "No port provided. Please try again.", flash[:alert]
      end

      should "set show_webauthn_status in session" do
        assert @controller.session[:show_webauthn_status]
      end
    end

    context "when the session contains an invalid port" do
      should "reject authentication without updating the credential or issuing a code" do
        session[:webauthn_authentication]["port"] = "3000@127.0.0.1:45671"
        @challenge = session[:webauthn_authentication]["challenge"]
        @origin = WebAuthn.configuration.allowed_origins.first
        @client = WebAuthn::FakeClient.new(@origin, encoding: false)
        WebauthnHelpers.create_credential(webauthn_credential: @webauthn_credential, client: @client)
        sign_count = @webauthn_credential.reload.sign_count

        authenticate_request

        assert_redirected_to root_url
        assert_equal "Invalid port. Please try again.", flash[:alert]
        assert_nil @verification.reload.otp
        assert_nil @verification.otp_expires_at
        assert_equal @verification_created_at + 2.minutes, @verification.path_token_expires_at
        assert_equal sign_count, @webauthn_credential.reload.sign_count
      end
    end
  end

  context "#successful_verification" do
    context "when proceeding authentication request" do
      setup do
        post(
          :authenticate,
          params: {
            webauthn_token: create(:webauthn_verification).path_token
          },
          format: :text
        )
        get :successful_verification
      end

      should respond_with :success

      should "set the title and body" do
        assert_includes response.body, "Success!"
        assert_includes response.body, "Please close this browser."
      end

      should "clear show_webauthn_status" do
        refute @controller.session[:show_webauthn_status]
      end
    end

    context "when not proceeding authentication request" do
      setup do
        get :successful_verification
      end

      should respond_with :not_found
    end
  end

  context "#failed_verification" do
    context "when proceeding authentication request" do
      setup do
        post(
          :authenticate,
          params: {
            webauthn_token: create(:webauthn_verification).path_token
          },
          format: :text
        )
        get :failed_verification
      end

      should respond_with :success

      should "set the title and body" do
        assert_includes response.body, "Error - Verification Failed"
        assert_includes response.body, "Please close this browser and try again."
      end

      should "clear show_webauthn_status" do
        refute @controller.session[:show_webauthn_status]
      end
    end

    context "when not proceeding authentication request" do
      setup do
        get :failed_verification
      end

      should respond_with :not_found
    end
  end

  context "#unreachable_client" do
    context "when proceeding authentication request" do
      setup do
        post(
          :authenticate,
          params: {
            webauthn_token: create(:webauthn_verification).path_token
          },
          format: :text
        )
        get :unreachable_client
      end

      should respond_with :success

      should "say the security device was verified and the gem command could not be confirmed" do
        assert_includes response.body, "Security Device Verified"
        assert_includes response.body, "this browser could not confirm that the gem command on this computer received it"
        assert_includes response.body, "Check your terminal."
      end

      should "clear show_webauthn_status" do
        refute @controller.session[:show_webauthn_status]
      end
    end

    context "when not proceeding authentication request" do
      setup do
        get :unreachable_client
      end

      should respond_with :not_found
    end
  end

  private

  def authenticate_request(time: @verification_created_at + 3.seconds, token: @token, challenge: @challenge, accept: nil)
    @request.headers["Accept"] = accept if accept
    travel_to time do
      post(
        :authenticate,
        params: {
          credentials:
            WebauthnHelpers.get_result(
              client: @client,
              challenge: challenge
            ),
          webauthn_token: token
        },
        format: :text
      )
    end
  end
end
