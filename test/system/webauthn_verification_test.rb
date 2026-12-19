# frozen_string_literal: true

require "application_system_test_case"

class WebAuthnVerificationTest < ApplicationSystemTestCase
  setup do
    @user = create(:user)
    create_webauthn_credential
    @verification = create(:webauthn_verification, user: @user, otp: nil, otp_expires_at: nil)
    @mock_client = MockClientServer.new
    @port = @mock_client.port
  end

  test "when verifying webauthn credential" do
    visit webauthn_verification_path(webauthn_token: @verification.path_token, params: { port: @port })

    assert_text "Authenticate with Security Device"
    assert_text "Authenticating as #{@user.handle}"

    click_on "Authenticate"

    assert_text "Success!"
    assert_current_path(successful_verification_webauthn_verification_path)
    assert_link_is_expired
    assert_successful_verification_not_found
  end

  test "when a server that does not answer with JSON redirects to the client" do
    visit webauthn_verification_path(webauthn_token: @verification.path_token, params: { port: @port })

    assert_text "Authenticate with Security Device"
    assert_text "Authenticating as #{@user.handle}"

    ActionDispatch::Request.any_instance.stubs(:accepts).returns([Mime::ALL])
    click_on "Authenticate"

    assert_text "Success!"
    assert_current_path(successful_verification_webauthn_verification_path)
    assert_link_is_expired
    assert_successful_verification_not_found
  end

  test "when verifying webauthn credential on safari" do
    assert_poll_status("pending")
    visit webauthn_verification_path(webauthn_token: @verification.path_token, params: { port: @port })

    assert_text "Authenticate with Security Device"
    assert_text "Authenticating as #{@user.handle}"

    click_on "Authenticate"

    Browser::Chrome.any_instance.stubs(:safari?).returns true

    assert_text "Success!"
    assert_current_path(successful_verification_webauthn_verification_path)

    assert_link_is_expired
    assert_poll_status("success")
    assert_successful_verification_not_found
  end

  test "when client closes connection during verification" do
    assert_poll_status("pending")
    visit webauthn_verification_path(webauthn_token: @verification.path_token, params: { port: @port })

    assert_text "Authenticate with Security Device"
    assert_text "Authenticating as #{@user.handle}"

    @mock_client.kill_server
    click_on "Authenticate"

    assert_text "Security Device Verified"
    assert_text "this browser could not confirm that the gem command on this computer received it"
    assert_current_path(unreachable_client_webauthn_verification_path)
    assert_no_text "Verification Failed"
    assert_link_is_expired
    assert_poll_status("success")
    assert_unreachable_client_not_found
  end

  test "when port given does not match the client port" do
    wrong_port = 1111
    visit webauthn_verification_path(webauthn_token: @verification.path_token, params: { port: wrong_port })

    assert_text "Authenticate with Security Device"
    assert_text "Authenticating as #{@user.handle}"

    click_on "Authenticate"

    assert_text "Security Device Verified"
    assert_current_path(unreachable_client_webauthn_verification_path)
    assert_no_text "Verification Failed"
    assert_link_is_expired
    assert_poll_status("success")
    assert_unreachable_client_not_found
  end

  test "when there is a client error" do
    @mock_client.response = @mock_client.bad_request_response
    visit webauthn_verification_path(webauthn_token: @verification.path_token, params: { port: @port })

    assert_text "Authenticate with Security Device"
    assert_text "Authenticating as #{@user.handle}"

    click_on "Authenticate"

    assert_text "Error - Verification Failed"
    assert_text "missing code parameter"
    assert_text "Please close this browser and try again."
    assert_link_is_expired
    assert_failed_verification_not_found
  end

  test "when the client response does not allow this origin" do
    @mock_client.response = @mock_client.mismatched_origin_response
    visit webauthn_verification_path(webauthn_token: @verification.path_token, params: { port: @port })

    assert_text "Authenticate with Security Device"
    assert_text "Authenticating as #{@user.handle}"

    click_on "Authenticate"

    assert_text "Security Device Verified"
    assert_current_path(unreachable_client_webauthn_verification_path)
    assert_link_is_expired
    assert_poll_status("success")
  end

  test "when webauthn verification is expired during verification" do
    visit webauthn_verification_path(webauthn_token: @verification.path_token, params: { port: @port })

    travel 3.minutes do
      assert_text "Authenticate with Security Device"
      assert_text "Authenticating as #{@user.handle}"

      click_on "Authenticate"

      assert redirect_to(failed_verification_webauthn_verification_path)
      assert_text "The token in the link you used has either expired or been used already."
      assert_text "Please close this browser and try again."
      assert_failed_verification_not_found
    end
  end

  def teardown
    @mock_client.kill_server
  end

  private

  def assert_link_is_expired
    visit webauthn_verification_path(webauthn_token: @verification.path_token, params: { port: @port })

    assert_current_path root_path
    assert_text "The token in the link you used has either expired or been used already."
  end

  def assert_poll_status(status)
    @api_key ||= create(:api_key, key: "12345", scopes: %i[push_rubygem], owner: @user)

    # Poll the JSON status endpoint via rack_test (authenticated with an API key
    # header) rather than the browser. using_driver restores the Playwright
    # driver on block exit, even if the assertion below fails, so the surrounding
    # browser-driven test can continue.
    Capybara.using_driver(:rack_test) do
      page.driver.header "AUTHORIZATION", "12345"

      visit status_api_v1_webauthn_verification_path(webauthn_token: @verification.path_token, format: :json)

      assert_equal status, JSON.parse(page.text)["status"]
    end
  end

  def assert_successful_verification_not_found
    visit successful_verification_webauthn_verification_path

    assert_text "Page not found."
  end

  def assert_failed_verification_not_found
    visit failed_verification_webauthn_verification_path

    assert_text "Page not found."
  end

  def assert_unreachable_client_not_found
    visit unreachable_client_webauthn_verification_path

    assert_text "Page not found."
  end

  class MockClientServer
    attr_writer :response
    attr_reader :port

    def initialize
      @server = TCPServer.new(0)
      @port = @server.addr[1]
      @response = success_response
      create_socket
    end

    def create_socket
      @thread = Thread.new do
        loop do
          socket = @server.accept
          request_line = socket.gets

          method, _req_uri, _protocol = request_line.split
          if method == "OPTIONS"
            socket.print options_response
            socket.close
            next # will be GET
          else
            socket.print @response
            socket.close
            break
          end
        end
      ensure
        @server.close
      end
      @thread.abort_on_exception = true
      @thread.report_on_exception = false
    end

    def kill_server
      Thread.kill(@thread)
    end

    def options_response
      <<~RESPONSE
        HTTP/1.1 204 No Content\r
        connection: close\r
        access-control-allow-origin: *\r
        access-control-allow-methods: POST\r
        access-control-allow-headers: Content-Type, Authorization, x-csrf-token\r
        \r
      RESPONSE
    end

    def success_response
      <<~RESPONSE
        HTTP/1.1 200 OK\r
        connection: close\r
        access-control-allow-origin: *\r
        access-control-allow-methods: POST\r
        access-control-allow-headers: Content-Type, Authorization, x-csrf-token\r
        content-type: text/plain\r
        content-length: 7\r
        \r
        success
      RESPONSE
    end

    def mismatched_origin_response
      <<~RESPONSE
        HTTP/1.1 200 OK\r
        connection: close\r
        access-control-allow-origin: rubygems.example\r
        access-control-allow-methods: POST\r
        access-control-allow-headers: Content-Type, Authorization, x-csrf-token\r
        content-type: text/plain\r
        content-length: 7\r
        \r
        success
      RESPONSE
    end

    def bad_request_response
      <<~RESPONSE
        HTTP/1.1 400 Bad Request\r
        connection: close\r
        access-control-allow-origin: *\r
        access-control-allow-methods: POST\r
        access-control-allow-headers: Content-Type, Authorization, x-csrf-token\r
        content-type: text/plain\r
        content-length: 22\r
        \r
        missing code parameter
      RESPONSE
    end
  end
end
