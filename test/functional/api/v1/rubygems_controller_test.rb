# frozen_string_literal: true

require "test_helper"

class Api::V1::RubygemsControllerTest < ActionController::TestCase
  include ActiveJob::TestHelper
  include StatsD::Instrument::Assertions

  should "route old paths to new controller" do
    get_route = { controller: "api/v1/rubygems", action: "show", id: "rails", format: "json" }

    assert_recognizes(get_route, "/api/v1/gems/rails.json")

    post_route = { controller: "api/v1/rubygems", action: "create" }

    assert_recognizes(post_route, path: "/api/v1/gems", method: :post)
  end

  def self.show_action_should_respond_to(format)
    context "with #{format.to_s.upcase} for a hosted gem" do
      setup do
        @rubygem = create(:rubygem)
        create(:version, rubygem: @rubygem)
        get :show, params: { id: @rubygem.slug }, format: format
      end

      should respond_with :success
      should "return a hash" do
        response = yield(@response.body) if block_given?

        refute_nil response
        assert_kind_of Hash, response
      end
    end

    context "with #{format.to_s.upcase} for a hosted gem with a period in its name" do
      setup do
        @rubygem = create(:rubygem, name: "foo.rb")
        create(:version, rubygem: @rubygem)
        get :show, params: { id: @rubygem.slug }, format: format
      end

      should respond_with :success
      should "return a hash" do
        response = yield(@response.body) if block_given?

        refute_nil response
        assert_kind_of Hash, response
      end
    end
  end

  context "When logged in" do
    setup do
      @user = create(:user)
      sign_in_as(@user)
    end

    context "On GET to show" do
      show_action_should_respond_to(:json) do |body|
        JSON.load body
      end

      show_action_should_respond_to(:yaml) do |body|
        YAML.safe_load body
      end
    end

    context "On GET to show for a gem whose newest release is for another platform" do
      setup do
        @rubygem = create(:rubygem)
        create(:version, rubygem: @rubygem, number: "0.3.8", description: "The old ruby release")
        java = create(:version, rubygem: @rubygem, number: "0.5.4", platform: "java", description: "The newest java release")
        java.gem_download.update!(count: 1234)
        get :show, params: { id: @rubygem.slug }, format: "json"
      end

      should "describe the newest version on any platform" do
        body = JSON.load(@response.body)

        assert_equal ["0.5.4", "java", "The newest java release", 1234],
          body.values_at("version", "platform", "info", "version_downloads")
      end
    end

    context "On GET to show for a gem whose only indexed version is a prerelease older than a yanked release" do
      setup do
        @rubygem = create(:rubygem)
        @prerelease = create(:version, rubygem: @rubygem, number: "2.0.0.pre", sha256: Digest::SHA2.base64digest("2.0.0.pre"))
        create(:version, :yanked, rubygem: @rubygem, number: "3.0.0")
        get :show, params: { id: @rubygem.slug }, format: "json"
      end

      should "describe the indexed prerelease" do
        body = JSON.load(@response.body)

        assert_equal ["2.0.0.pre", @prerelease.sha256_hex, "#{Gemcutter::PROTOCOL}://#{Gemcutter::HOST}/gems/#{@prerelease.gem_file_name}"],
          body.values_at("version", "sha", "gem_uri")
      end
    end

    context "On GET to show for a gem that not hosted" do
      setup do
        @rubygem = create(:rubygem)

        assert_predicate @rubygem.versions.count, :zero?
        get :show, params: { id: @rubygem.slug }, format: "json"
      end

      should respond_with :not_found

      should "say gem could not be found" do
        assert_equal "This rubygem could not be found.", @response.body
      end
    end

    context "On GET to show for a gem that doesn't exist" do
      setup do
        @name = generate(:name)

        refute Rubygem.exists?(name: @name)
        get :show, params: { id: @name }, format: "json"
      end

      should respond_with :not_found

      should "say the rubygem was not found" do
        assert_match(/not be found/, @response.body)
      end
    end

    context "On GET to show for a gem that's yanked" do
      setup do
        @rubygem = create(:rubygem)
        create(:version, rubygem: @rubygem, number: "1.0.0", indexed: false)
        get :show, params: { id: @rubygem.slug }, format: "json"
      end

      should respond_with :not_found

      should "say gem could not be found" do
        assert_equal "This rubygem could not be found.", @response.body
      end
    end

    context "On GET to show for a gem with dependencies that have missing rubygem" do
      setup do
        @rubygem = create(:rubygem)
        @version = create(:version, rubygem: @rubygem)

        @runtime_dependency = create(:dependency, :runtime, version: @version)
        @runtime_dependency.rubygem.update_column(:name, "foo")
        @missing_dependency = create(:dependency, :runtime, version: @version)
        @missing_dependency.rubygem.update_column(:name, "missing")
        @missing_dependency.update_column(:rubygem_id, nil)

        get :show, params: { id: @rubygem.slug }, format: "json"
      end

      should respond_with :success
      should "show only dependencies that have rubygem" do
        assert_match(/foo/, @response.body)
        refute_match(/missing/, @response.body)
      end
    end
  end

  context "CORS" do
    setup do
      rubygem = create(:rubygem, name: "ZenTest")
      create(:version, rubygem: rubygem)
    end

    should "Returns the response CORS headers" do
      @request.env["HTTP_ORIGIN"] = "https://pages.github.com/"
      get :show, params: { id: "ZenTest" }, format: "json"

      assert_response :ok
      assert_equal "*", @response.headers["Access-Control-Allow-Origin"]
      assert_equal "GET", @response.headers["Access-Control-Allow-Methods"]
      assert_equal "1728000", @response.headers["Access-Control-Max-Age"]
    end

    should "Send the CORS preflight OPTIONS request" do
      @request.env["HTTP_ORIGIN"] = "https://pages.github.com/"
      process :show, method: :options, params: { id: "ZenTest" }

      assert_response :ok
      assert_equal "*", @response.headers["Access-Control-Allow-Origin"]
      assert_equal "GET", @response.headers["Access-Control-Allow-Methods"]
      assert_equal "X-Requested-With, X-Prototype-Version", @response.headers["Access-Control-Allow-Headers"]
      assert_equal "1728000", @response.headers["Access-Control-Max-Age"]
      assert_equal "", @response.body
    end
  end

  def self.index_action_should_respond_to(format)
    context "with #{format.to_s.upcase} for a list of gems" do
      setup do
        @mygems = [create(:rubygem, name: "SomeGem"), create(:rubygem, name: "AnotherGem")]
        @mygems.each do |rubygem|
          create(:version, rubygem: rubygem)
          create(:ownership, user: @user, rubygem: rubygem)
        end

        @other_user = create(:user)
        @not_my_rubygem = create(:rubygem, name: "NotMyGem")
        create(:version, rubygem: @not_my_rubygem)
        create(:ownership, user: @other_user, rubygem: @not_my_rubygem)

        get :index, format: format
      end

      should respond_with :success

      should "return a hash" do
        refute_nil(yield(@response.body))
      end
      should "only return my gems" do
        gem_names = yield(@response.body).pluck("name").sort

        assert_equal %w[AnotherGem SomeGem], gem_names
      end
    end
  end

  context "with index and push rubygem api key scope" do
    setup do
      @api_key = create(:api_key, key: "12345", scopes: %i[push_rubygem index_rubygems])
      @user = @api_key.user

      @request.env["HTTP_AUTHORIZATION"] = "12345"
    end

    context "On GET to index" do
      index_action_should_respond_to :json do |body|
        JSON.load body
      end

      index_action_should_respond_to :yaml do |body|
        YAML.safe_load body
      end
    end

    context "when user email is unconfirmed" do
      setup do
        @user.update!(email_confirmed: false)
        post :create, body: gem_file(&:read)
      end

      should respond_with :forbidden

      should "return email confirmation error" do
        assert_match "Please confirm your email address", @response.body
      end

      should "not register any gem" do
        assert_equal 0, Rubygem.count
      end
    end

    context "When mfa for UI and API is enabled" do
      setup do
        @user.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
      end

      context "On post to create for new gem without OTP" do
        setup do
          post :create, body: gem_file(&:read)
        end
        should respond_with :unauthorized

        should "return body that starts with MFA enabled message" do
          assert @response.body.start_with?("You have enabled multifactor authentication")
        end
      end

      context "On post to create for new gem with incorrect OTP" do
        setup do
          @request.env["HTTP_OTP"] = (ROTP::TOTP.new(@user.totp_seed).now.to_i.succ % 1_000_000).to_s
          post :create, body: gem_file(&:read)
        end
        should respond_with :unauthorized
      end

      context "On post to create for new gem with correct OTP" do
        setup do
          @request.env["HTTP_OTP"] = ROTP::TOTP.new(@user.totp_seed).now
          post :create, body: gem_file(&:read)
        end
        should respond_with :success
        should "register new gem" do
          assert_equal 1, Rubygem.count
          assert_equal @user, Rubygem.last.ownerships.first.user
          assert_equal "Successfully registered gem: test (0.0.0)", @response.body
        end
      end
    end

    context "When mfa for UI and gem signin is enabled" do
      setup do
        @user.enable_totp!(ROTP::Base32.random_base32, :ui_and_gem_signin)
      end

      context "Api key has mfa enabled" do
        setup do
          @api_key.mfa = true
          @api_key.save!
          post :create, body: gem_file(&:read)
        end
        should respond_with :unauthorized
      end

      context "On POST to create for new gem" do
        setup do
          post :create, body: gem_file(&:read)
        end
        should respond_with :success
        should "register new gem" do
          assert_equal 1, Rubygem.count
          assert_equal @user, Rubygem.last.versions.first.pusher
          assert_equal "Successfully registered gem: test (0.0.0)", @response.body
        end
        should "add user as confirmed owner" do
          ownership = Rubygem.last.ownerships.first

          assert_equal @user, ownership.user
          assert_predicate ownership, :confirmed?
        end
      end
    end

    context "On POST to create for new gem" do
      setup do
        post :create, body: gem_file(&:read)
      end
      should respond_with :success
      should "register new gem" do
        assert_equal 1, Rubygem.count
        assert_equal @user, Rubygem.last.versions.first.pusher
        assert_equal "Successfully registered gem: test (0.0.0)", @response.body
      end
      should "add user as confirmed owner" do
        ownership = Rubygem.last.ownerships.first

        assert_equal @user, ownership.user
        assert_predicate ownership, :confirmed?
      end
    end

    context "On POST to create" do
      should "measure the per-gem lock wait and the inline after-write" do
        datagrams = capture_statsd_datagrams { post :create, body: gem_file(&:read) }

        assert_response :success
        assert(datagrams.any? { |d| d.name == "advisory_xact_lock.wait" && d.tags.include?("lock:rubygem_version_reorder") })
        assert_equal(1, datagrams.count { |d| d.name == "after_version_write_job.perform" })
      end

      should "track a successful push with Datadog AppSec" do
        span = with_appsec_trace { post :create, body: gem_file(&:read) }

        assert_equal "true", span.get_tag("appsec.events.gem.push.success.track")
        assert_equal @user.id.to_s, span.get_tag("appsec.events.gem.push.success.usr.id")
        assert_equal "test", span.get_tag("appsec.events.gem.push.success.gem.name")
        assert_equal "0.0.0", span.get_tag("appsec.events.gem.push.success.gem.version")
      end

      should "track a failed push with Datadog AppSec" do
        span = with_appsec_trace { post :create, body: "really bad gem" }

        assert_equal "true", span.get_tag("appsec.events.gem.push.failure.track")
        assert_equal @user.id.to_s, span.get_tag("appsec.events.gem.push.failure.usr.id")
        assert_nil span.get_tag("appsec.events.gem.push.failure.gem.version")
      end

      should "tag the AppSec push event with the actor" do
        span = with_appsec_trace { post :create, body: gem_file(&:read) }

        assert_equal @user.to_gid.to_s, span.get_tag("appsec.events.gem.push.success.actor.gid")
        assert_equal "user", span.get_tag("appsec.events.gem.push.success.actor.type")
      end

      context "push log line" do
        include SemanticLogger::Test::Minitest

        setup do
          @logger = SemanticLogger::Test::CaptureLogEvents.new
          @controller.stubs(:logger).returns(@logger)
        end

        should "log a successful push with the actor, gem, edge and request fields" do
          ActionDispatch::Request.any_instance.stubs(:uuid).returns("req-123")

          post :create, body: gem_file(&:read)

          event = @logger.events.sole

          assert_semantic_logger_event(event, level: :info, message: "gem.push.success")
          assert_equal @user.to_gid.to_s, event.payload.dig(:actor, :gid)
          assert_equal "user", event.payload.dig(:actor, :type)
          assert_kind_of Integer, event.payload.dig(:actor, :account_age_seconds)
          refute event.payload[:actor].key?(:repository)
          assert_equal @user.id.to_s, event.payload[:"usr.id"]
          assert_equal "test", event.payload[:"gem.name"]
          assert_equal "0.0.0", event.payload[:"gem.version"]
          assert_equal "req-123", event.payload[:request_id]
          assert event.payload[:edge_bypassed]
        end

        should "not flag a push carrying the edge proxy token as bypassed" do
          @request.headers["RUBYGEMS-PROXY-TOKEN"] = "abc"

          stub_const(Gemcutter::RequestIpAddress, :PROXY_TOKENS, ["abc"]) do
            post :create, body: gem_file(&:read)
          end

          refute @logger.events.sole.payload[:edge_bypassed]
        end

        should "log a failed push without gem version" do
          post :create, body: "really bad gem"

          event = @logger.events.sole

          assert_semantic_logger_event(event, level: :info, message: "gem.push.failure")
          assert_equal @user.to_gid.to_s, event.payload.dig(:actor, :gid)
          refute event.payload.key?(:"gem.version")
        end

        should "log a trusted publisher push with the workflow as the actor and no account age" do
          publisher = create(:oidc_trusted_publisher_github_action)
          create(:api_key, owner: publisher, key: "tp-key", scopes: %i[push_rubygem])
          @request.env["HTTP_AUTHORIZATION"] = "tp-key"

          post :create, body: "really bad gem"

          event = @logger.events.sole
          actor = event.payload[:actor]

          assert_equal publisher.to_gid.to_s, actor[:gid]
          assert_equal "trusted_publisher", actor[:type]
          assert_equal publisher.repository, actor[:repository]
          assert_equal publisher.workflow_slug, actor[:workflow]
          assert_equal publisher.repository_owner_id, actor[:repository_owner_id]
          refute actor.key?(:account_age_seconds)
          refute event.payload.key?(:"usr.id")
        end

        should "not fail an already-processed push when logging raises" do
          @logger.stubs(:info).raises(RuntimeError, "logging is down")

          post :create, body: gem_file(&:read)

          assert_response :success
          assert_equal 1, Rubygem.count
        end
      end
    end

    context "On POST to create for existing gem" do
      context "with confirmed ownership" do
        setup do
          create(:global_web_hook, user: @user, url: "http://example.org")
          rubygem = create(:rubygem, name: "test")
          create(:ownership, rubygem: rubygem, user: @user)
          create(:version, rubygem: rubygem, number: "0.0.0", updated_at: 1.year.ago, created_at: 1.year.ago)
        end
        should "respond_with success" do
          post :create, body: gem_file("test-1.0.0.gem", &:read)

          assert_response :success
        end
        should "register new version" do
          post :create, body: gem_file("test-1.0.0.gem", &:read)

          assert_equal @user, Rubygem.last.ownerships.first.user
          assert_equal 1, Rubygem.last.ownerships.count
          assert_equal 2, Rubygem.last.versions.count
          assert_equal "Successfully registered gem: test (1.0.0)", @response.body
        end
        should "enqueue jobs" do
          assert_enqueued_jobs 1, only: ActionMailer::MailDeliveryJob do
            assert_enqueued_jobs 6, only: FastlyPurgeJob do
              assert_enqueued_jobs 1, only: NotifyWebHookJob do
                assert_enqueued_jobs 1, only: Indexer do
                  assert_enqueued_jobs 1, only: ReindexRubygemJob do
                    post :create, body: gem_file("test-1.0.0.gem", &:read)
                  end
                end
              end
            end
          end
        end
      end

      context "with unconfirmed ownership" do
        setup do
          create(:global_web_hook, user: @user, url: "http://example.org")
          rubygem = create(:rubygem, name: "test")
          create(:ownership, :unconfirmed, rubygem: rubygem, user: @user)
          create(:version, rubygem: rubygem, number: "0.0.0", updated_at: 1.year.ago, created_at: 1.year.ago)
          assert_no_enqueued_jobs do
            post :create, body: gem_file("test-1.0.0.gem", &:read)
          end
        end
        should respond_with :forbidden
      end
    end

    context "On POST to create for a repush" do
      setup do
        rubygem = create(:rubygem, name: "test")
        create(:ownership, rubygem: rubygem, user: @user)

        @date = 1.year.ago
        @version = create(:version,
                          rubygem: rubygem,
                          number: "0.0.0",
                          updated_at: @date,
                          created_at: @date,
                          summary: "Freewill",
                          authors: ["Geddy Lee"],
                          built_at: @date)

        post :create, body: gem_file(&:read)
      end
      should respond_with :conflict
      should "not register new version" do
        version = Rubygem.last.reload.most_recent_version

        assert_equal @date.to_fs(:db), version.built_at.to_fs(:db), "(date)"
        assert_equal "Freewill", version.summary, "(summary)"
        assert_equal "Geddy Lee", version.authors, "(authors)"
      end
    end

    context "On POST to create with bad gem" do
      setup do
        post :create, body: "really bad gem"
      end
      should respond_with :unprocessable_content
      should "not register gem" do
        assert_predicate Rubygem.count, :zero?
        assert_match(/RubyGems\.org cannot process this gem/, @response.body)
      end
    end

    context "On POST to create with an underscore or dash variant of an existing gem" do
      setup do
        existing = create(:rubygem, name: "t_es-t", downloads: 3002)
        create(:version, rubygem: existing, number: "1.0.0", platform: "ruby")
        post :create, body: gem_file("test-1.0.0.gem", &:read)
      end

      should respond_with :forbidden
      should "not register new gem" do
        assert_equal 1, Rubygem.count
        assert_equal "There was a problem saving your gem: Name 'test' is too similar to an existing gem named 't_es-t'", @response.body
      end
    end

    context "On POST to create with a variant of a gem whose only recent release has a lower number" do
      setup do
        existing = create(:rubygem, name: "t_es-t", downloads: 3002)
        create(:version, rubygem: existing, number: "2.0.0", platform: "java", created_at: 6.years.ago)
        create(:version, rubygem: existing, number: "1.0.0", created_at: 1.day.ago)
        post :create, body: gem_file("test-1.0.0.gem", &:read)
      end

      should respond_with :forbidden
      should "not register the new gem" do
        assert_nil Rubygem.find_by(name: "test")
        assert_equal "There was a problem saving your gem: Name 'test' is too similar to an existing gem named 't_es-t'", @response.body
      end
    end

    context "On POST to create with a variant of a gem with no recent release" do
      setup do
        existing = create(:rubygem, name: "t_es-t", downloads: 3002)
        create(:version, rubygem: existing, number: "2.0.0", platform: "java", created_at: 6.years.ago)
        create(:version, rubygem: existing, number: "1.0.0", created_at: 6.years.ago)
        post :create, body: gem_file("test-1.0.0.gem", &:read)
      end

      should respond_with :success

      should "register the new gem" do
        assert_equal ["1.0.0"], Rubygem.find_by!(name: "test").versions.pluck(:number)
      end
    end

    context "On POST to create for someone else's gem" do
      setup do
        @other_user = create(:user)
        @rubygem = create(:rubygem, name: "test", number: "0.0.0", owners: [@other_user])
        create(:global_web_hook, user: @user, url: "http://example.org")

        assert_no_enqueued_jobs do
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end
      end
      should respond_with 403
      should "not allow new version to be saved" do
        assert_equal 1, @rubygem.ownerships.size
        assert_equal @other_user, @rubygem.ownerships.first.user
        assert_equal 1, @rubygem.versions.size
        assert_includes @response.body, "You do not have permission to push to this gem."
      end
    end

    context "On POST to create with reserved gem name" do
      setup do
        gem = build_gem(new_gemspec("rubygems", "2.0.0", "Gemcutter", "ruby"))
        create(:gem_name_reservation, name: "rubygems")
        post :create, body: gem.read
      end
      should respond_with 403
      should "not register gem" do
        assert_predicate Rubygem.count, :zero?
        assert_match(/This gem name is reserved. You are not allowed to push this gem./, @response.body)
      end
    end

    context "with elasticsearch down" do
      setup do
        rubygem = create(:rubygem, name: "test")
        create(:ownership,
               rubygem: rubygem,
               user: @user)
        create(:version,
               rubygem: rubygem,
               number: "0.0.0",
               updated_at: 1.year.ago,
               created_at: 1.year.ago)
      end
      should "POST to create for existing gem should not fail" do
        elasticsearch_down do
          post :create, body: gem_file("test-1.0.0.gem", &:read)

          assert_response :success
          assert_equal @user, Rubygem.last.ownerships.first.user
          assert_equal 1, Rubygem.last.ownerships.count
          assert_equal 2, Rubygem.last.versions.count
          assert_equal "Successfully registered gem: test (1.0.0)", @response.body
        end
      end
    end
  end

  context "push to create with mfa required" do
    setup do
      @user = create(:api_key, key: "12345", scopes: %w[push_rubygem]).user
      @request.env["HTTP_AUTHORIZATION"] = "12345"
    end

    context "new gem without MFA enabled" do
      setup do
        post :create, body: gem_file("mfa-required-1.0.0.gem", &:read)
      end
      should respond_with :forbidden
    end

    context "new gem with correct OTP" do
      setup do
        @user.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
        @request.env["HTTP_OTP"] = ROTP::TOTP.new(@user.totp_seed).now
        post :create, body: gem_file("mfa-required-1.0.0.gem", &:read)
      end
      should respond_with :success
      should "register new gem" do
        assert_equal 1, Rubygem.count
        assert_equal @user, Rubygem.last.ownerships.first.user
        assert_equal "Successfully registered gem: mfa_required (1.0.0)", @response.body
      end
    end

    context "for existing gem" do
      setup do
        rubygem = create(:rubygem, name: "mfa_required")
        create(:ownership, rubygem: rubygem, user: @user)
        create(:version, rubygem: rubygem, number: "0.0.0")
      end

      context "by user without mfa" do
        setup do
          post :create, body: gem_file("mfa-required-1.0.0.gem", &:read)
        end

        should respond_with :forbidden
      end

      context "by user with mfa" do
        setup do
          @user.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
          @request.env["HTTP_OTP"] = ROTP::TOTP.new(@user.totp_seed).now
          post :create, body: gem_file("mfa-required-1.0.0.gem", &:read)
        end

        should respond_with :success
        should "register new version" do
          assert_equal 1, Rubygem.count
          assert_equal 2, Rubygem.last.versions.count
        end
      end
    end

    context "rubygems_mfa_required already enabled" do
      setup do
        @rubygem = create(:rubygem, name: "test")
        create(:ownership, rubygem: @rubygem, user: @user)
        create(:version, rubygem: @rubygem, number: "0.0.0", metadata: { "rubygems_mfa_required" => "true" })
      end

      context "by user without mfa" do
        setup do
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end

        should respond_with :forbidden

        should "show error message" do
          assert_equal "Rubygem requires owners to enable MFA. You must enable MFA before pushing new version.", @response.body
        end
      end

      context "by user with mfa" do
        setup do
          @user.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
          @request.env["HTTP_OTP"] = ROTP::TOTP.new(@user.totp_seed).now
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end

        should respond_with :success
        should "register new version" do
          assert_equal 1, Rubygem.count
          assert_equal 2, Rubygem.last.versions.count
        end
        should "disable mfa requirement" do
          refute_predicate @rubygem, :metadata_mfa_required?
        end
      end
    end

    context "when mfa is required" do
      setup do
        User.any_instance.stubs(:mfa_required?).returns true
      end

      context "by user with mfa disabled" do
        setup do
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end

        should respond_with :forbidden

        should "show error message" do
          mfa_error = I18n.t("multifactor_auths.api.mfa_required_not_yet_enabled").chomp

          assert_includes @response.body, mfa_error
        end
      end

      context "by user on `ui_only` level" do
        setup do
          @user.enable_totp!(ROTP::Base32.random_base32, :ui_only)
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end

        should respond_with :forbidden

        should "show error message" do
          mfa_error = I18n.t("multifactor_auths.api.mfa_required_weak_level_enabled").chomp

          assert_includes @response.body, mfa_error
        end
      end

      context "by user on `ui_and_gem_signin` level" do
        setup do
          @user.enable_totp!(ROTP::Base32.random_base32, :ui_and_gem_signin)
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end

        should respond_with :success

        should "not show error message" do
          refute_includes @response.body, I18n.t("multifactor_auths.api.mfa_required_not_yet_enabled").chomp
          refute_includes @response.body, I18n.t("multifactor_auths.api.mfa_required_weak_level_enabled").chomp
        end
      end

      context "by user on `ui_and_api` level" do
        setup do
          @user.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
          @request.env["HTTP_OTP"] = ROTP::TOTP.new(@user.totp_seed).now
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end

        should respond_with :success

        should "not show error message" do
          refute_includes @response.body, I18n.t("multifactor_auths.api.mfa_required_not_yet_enabled").chomp
          refute_includes @response.body, I18n.t("multifactor_auths.api.mfa_required_weak_level_enabled").chomp
        end
      end
    end

    context "when mfa is recommended" do
      setup do
        User.any_instance.stubs(:mfa_recommended?).returns true
      end

      context "by user with mfa disabled" do
        setup do
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end

        should "include mfa setup warning" do
          assert_includes @response.body, I18n.t("multifactor_auths.api.mfa_recommended_not_yet_enabled").chomp
        end
      end

      context "by user on `ui_only` mfa level" do
        setup do
          @user.enable_totp!(ROTP::Base32.random_base32, :ui_only)
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end

        should "include change mfa level warning" do
          assert_includes @response.body, I18n.t("multifactor_auths.api.mfa_recommended_weak_level_enabled").chomp
        end
      end

      context "by user on `ui_and_gem_signin` mfa level" do
        setup do
          @user.enable_totp!(ROTP::Base32.random_base32, :ui_and_gem_signin)
          @request.env["HTTP_OTP"] = ROTP::TOTP.new(@user.totp_seed).now
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end

        should respond_with :success
        should "not include mfa warning" do
          refute_includes @response.body, I18n.t("multifactor_auths.api.mfa_recommended_not_yet_enabled").chomp
          refute_includes @response.body, I18n.t("multifactor_auths.api.mfa_recommended_weak_level_enabled").chomp
        end
      end

      context "by user on `ui_and_api` mfa level" do
        setup do
          @user.enable_totp!(ROTP::Base32.random_base32, :ui_and_api)
          @request.env["HTTP_OTP"] = ROTP::TOTP.new(@user.totp_seed).now
          post :create, body: gem_file("test-1.0.0.gem", &:read)
        end

        should respond_with :success
        should "not include mfa warning" do
          refute_includes @response.body, I18n.t("multifactor_auths.api.mfa_recommended_not_yet_enabled").chomp
          refute_includes @response.body, I18n.t("multifactor_auths.api.mfa_recommended_weak_level_enabled").chomp
        end
      end
    end
  end

  context "push with api key with gem scoped" do
    context "to a gem with ownership removed" do
      setup do
        ownership = create(:ownership, user: create(:user), rubygem: create(:rubygem, name: "test-gem123"))
        @api_key = create(:api_key, key: "12343", owner: ownership.user, ownership: ownership, scopes: %i[push_rubygem])
        ownership.destroy!
        @request.env["HTTP_AUTHORIZATION"] = "12343"

        post :create, body: gem_file("test-1.0.0.gem", &:read)
      end

      should respond_with :forbidden

      should "#render_soft_deleted_api_key and display an error" do
        assert_equal "An invalid API key cannot be used. Please delete it and create a new one.", @response.body
      end
    end

    context "to a different gem" do
      setup do
        ownership = create(:ownership, user: create(:user), rubygem: create(:rubygem, name: "test-gem"))
        create(:api_key, key: "12343", owner: ownership.user, ownership: ownership, scopes: %i[push_rubygem])
        @request.env["HTTP_AUTHORIZATION"] = "12343"

        post :create, body: gem_file("test-1.0.0.gem", &:read)
      end

      should respond_with :forbidden

      should "say gem scope is invalid" do
        assert_equal "This API key cannot perform the specified action on this gem.", @response.body
      end
    end

    context "to the gem being pushed" do
      setup do
        ownership = create(:ownership, user: create(:user), rubygem: create(:rubygem, name: "test"))
        create(:api_key, key: "12343", owner: ownership.user, ownership: ownership, scopes: %i[push_rubygem])
        @request.env["HTTP_AUTHORIZATION"] = "12343"

        post :create, body: gem_file("test-1.0.0.gem", &:read)
      end

      should respond_with :ok
    end
  end

  context "create with a soft deleted api key" do
    setup do
      create(:ownership, user: create(:user), rubygem: create(:rubygem, name: "test"))
      create(:api_key, key: "12343", scopes: %i[push_rubygem]).soft_delete!
      @request.env["HTTP_AUTHORIZATION"] = "12343"

      post :create, body: gem_file("test-1.0.0.gem", &:read)
    end

    should respond_with :forbidden

    should "#render_soft_deleted_api_key and display an error" do
      assert_equal "An invalid API key cannot be used. Please delete it and create a new one.", @response.body
    end
  end

  context "with incorrect api key" do
    context "on GET to index with JSON for a list of gems without api key" do
      setup do
        get :index, format: "json"
      end
      should "deny access" do
        assert_response :unauthorized
        assert_equal "Access Denied. Please sign up for an account at https://rubygems.org",
                     @response.body
      end
    end

    context "on GET to index without index rubygem scope" do
      setup do
        create(:api_key, key: "12345", scopes: %i[push_rubygem])
        @request.env["HTTP_AUTHORIZATION"] = "12345"
        get :index, format: :json
      end

      should respond_with :forbidden
    end

    context "on POST to create without push rubygem scope" do
      setup do
        create(:api_key, key: "12343")
        @request.env["HTTP_AUTHORIZATION"] = "12343"

        post :create, body: gem_file("test-1.0.0.gem", &:read)
      end
      should respond_with :forbidden

      should "return body that includes the denied access message" do
        assert_includes @response.body, "This API key cannot perform the specified action on this gem."
      end
    end
  end

  %w[json xml yaml].each do |format|
    context "on GET to show for an unknown gem with #{format} format" do
      setup do
        get :show, params: { id: "rials" }, format: format
      end

      should "return a 404" do
        assert_response :not_found
      end

      should "say gem could not be found" do
        assert_equal "This rubygem could not be found.", @response.body
      end
    end
  end

  context "on GET to reverse_dependencies" do
    setup do
      @dependency = create(:rubygem)
      @gem_one = create(:rubygem)
      @gem_two = create(:rubygem)
      @gem_three = create(:rubygem)
      version_one = create(:version, rubygem: @gem_one)
      version_two = create(:version, rubygem: @gem_two)
      version_three = create(:version, rubygem: @gem_three)

      create(:dependency, :runtime, version: version_one, rubygem: @dependency)
      create(:dependency, :development, version: version_two, rubygem: @dependency)
      create(:dependency, :runtime, version: version_three, rubygem: @dependency)
    end

    should "return names of reverse dependencies" do
      get :reverse_dependencies, params: { id: @dependency.slug }, format: "json"

      assert_response :success
      assert_equal "max-age=3600, stale-while-revalidate=1800, stale-if-error=1800", @response.headers["Surrogate-Control"]
      assert_equal "gem/#{@dependency.name}/reverse_dependencies", @response.headers["Surrogate-Key"]
      gems = JSON.load(@response.body)

      assert_equal 3, gems.size

      assert_includes gems, @gem_one.name
      assert_includes gems, @gem_two.name
      assert_includes gems, @gem_three.name
    end

    should "cache reverse dependencies per gem and normalized scope" do
      Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)

      get :reverse_dependencies, params: { id: @dependency.slug }, format: "json"

      assert_response :success
      assert_equal [@gem_one.name, @gem_two.name, @gem_three.name].sort, JSON.load(@response.body).sort

      gem_four = create(:rubygem)
      version_four = create(:version, rubygem: gem_four)
      create(:dependency, :runtime, version: version_four, rubygem: @dependency)

      get :reverse_dependencies, params: { id: @dependency.slug }, format: "yaml"

      assert_response :success
      assert_equal [@gem_one.name, @gem_two.name, @gem_three.name].sort, YAML.safe_load(@response.body).sort

      get :reverse_dependencies, params: { id: @dependency.slug, only: "unknown" }, format: "json"

      assert_response :success
      assert_equal [@gem_one.name, @gem_two.name, @gem_three.name].sort, JSON.load(@response.body).sort

      get :reverse_dependencies, params: { id: @dependency.slug, only: "runtime" }, format: "json"

      assert_response :success
      assert_equal [@gem_one.name, @gem_three.name, gem_four.name].sort, JSON.load(@response.body).sort

      get :reverse_dependencies, params: { id: @dependency.slug, only: "development" }, format: "json"

      assert_response :success
      assert_equal [@gem_two.name], JSON.load(@response.body)

      other_dependency = create(:rubygem)
      other_dependent = create(:rubygem)
      create(:dependency, :runtime, version: create(:version, rubygem: other_dependent), rubygem: other_dependency)

      get :reverse_dependencies, params: { id: other_dependency.slug }, format: "json"

      assert_response :success
      assert_equal [other_dependent.name], JSON.load(@response.body)
    end

    context "with only=development" do
      should "only return names of reverse development dependencies" do
        get :reverse_dependencies,
            params: { id: @dependency.slug,
                      only: "development",
                      format: "json" }

        assert_response :success

        gems = JSON.load(@response.body)

        assert_equal 1, gems.size

        assert_includes gems, @gem_two.name
      end
    end

    context "with only=runtime" do
      should "only return names of reverse development dependencies" do
        get :reverse_dependencies,
            params: { id: @dependency.slug,
                      only: "runtime",
                      format: "json" }

        assert_response :success

        gems = JSON.load(@response.body)

        assert_equal 2, gems.size

        assert_includes gems, @gem_one.name
        assert_includes gems, @gem_three.name
      end
    end
  end

  context "Datadog identity for API key pushes" do
    setup do
      @user = create(:user, handle: "appsec_api_pusher")
      @api_key = create(:api_key, owner: @user, key: "user-push-key", scopes: %i[push_rubygem])
    end

    should "identify the key's user on an allowed push" do
      @request.env["HTTP_AUTHORIZATION"] = "user-push-key"

      span = with_appsec_trace { post :create, body: gem_file(&:read) }

      assert_response :success
      assert_equal @user.id.to_s, span.get_tag("usr.id")
      assert_equal Digest::SHA256.hexdigest("appsec_api_pusher"), span.get_tag("usr.login")
      assert_no_api_key_rejection span
    end

    should "identify the key's user, not the signed-in session user" do
      sign_in_as(create(:user))
      @request.env["HTTP_AUTHORIZATION"] = "user-push-key"
      identity = Datadog::Kit::Identity
      set_user = identity.method(:set_user)
      identified_users = []
      identity.define_singleton_method(:set_user) do |*args, **kwargs|
        identified_users << kwargs.fetch(:id)
        set_user.call(*args, **kwargs)
      end

      span = with_appsec_trace { post :create, body: gem_file(&:read) }

      assert_response :success
      assert_equal @user.id.to_s, span.get_tag("usr.id")
      assert_equal [@user.id.to_s], identified_users
    ensure
      identity.define_singleton_method(:set_user, set_user) if set_user
    end

    should "not identify a user for a trusted publisher key" do
      pending_trusted_publisher = create(:oidc_pending_trusted_publisher, rubygem_name: "test", user: @user)
      api_key = create(:api_key, owner: pending_trusted_publisher.trusted_publisher, key: "tp-push-key", scopes: %i[push_rubygem])
      create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: @user)
      sign_in_as(@user)
      @request.env["HTTP_AUTHORIZATION"] = "tp-push-key"

      span = with_appsec_trace { post :create, body: gem_file(&:read) }

      assert_response :success
      assert Rubygem.exists?(name: "test")
      assert_nil span.get_tag("usr.id")
      assert_nil span.get_tag("usr.login")
      assert_no_api_key_rejection span
    end

    should "track an authentication failure without identity for unknown and expired keys" do
      @api_key.update_column(:expires_at, 1.minute.ago)
      sign_in_as(@user)

      ["user-push-key", "not-a-real-key"].each do |key|
        @request.env["HTTP_AUTHORIZATION"] = key

        span = with_appsec_trace { post :create, body: gem_file(&:read) }

        assert_response :unauthorized
        assert_equal "Access Denied. Please sign up for an account at https://rubygems.org", @response.body
        assert_equal "true", span.get_tag("appsec.events.api_key.authentication.failure.track")
        assert_nil span.get_tag("appsec.events.api_key.authorization.failure.track")
        assert_nil span.get_tag("usr.id")
        assert_nil span.get_tag("appsec.events.gem.push.success.track")
        assert_equal({ "api_key.authentication.failure" => 1 }, @appsec_event_calls)
        assert_no_secret span, key
      end
      assert_no_push_side_effects
    end

    should "not track an authentication failure when no key is sent" do
      span = with_appsec_trace { post :create, body: gem_file(&:read) }

      assert_response :unauthorized
      assert_nil span.get_tag("usr.id")
      assert_nil span.get_tag("appsec.events.gem.push.success.track")
      assert_no_api_key_rejection span
      assert_no_push_side_effects
    end

    should "track an authorization failure for a user with an unconfirmed email" do
      @user.update!(email_confirmed: false)
      @request.env["HTTP_AUTHORIZATION"] = "user-push-key"

      span = with_appsec_trace { post :create, body: gem_file(&:read) }

      assert_response :forbidden
      assert_equal "Please confirm your email address before using the API. Check your inbox for a confirmation link.", @response.body
      assert_api_key_authorization_failure span, "email_not_confirmed"
      assert_no_push_side_effects
    end

    should "track an authorization failure for a soft-deleted key" do
      @api_key.soft_delete!
      @request.env["HTTP_AUTHORIZATION"] = "user-push-key"

      span = with_appsec_trace { post :create, body: gem_file(&:read) }

      assert_response :forbidden
      assert_equal "An invalid API key cannot be used. Please delete it and create a new one.", @response.body
      assert_api_key_authorization_failure span, "soft_deleted"
      assert_no_push_side_effects
    end
  end

  private

  def assert_no_api_key_rejection(span)
    assert_nil span.get_tag("appsec.events.api_key.authentication.failure.track")
    assert_nil span.get_tag("appsec.events.api_key.authorization.failure.track")
  end

  def assert_api_key_authorization_failure(span, reason)
    assert_equal "true", span.get_tag("appsec.events.api_key.authorization.failure.track")
    assert_equal reason, span.get_tag("appsec.events.api_key.authorization.failure.reason")
    assert_nil span.get_tag("appsec.events.api_key.authentication.failure.track")
    assert_equal @user.id.to_s, span.get_tag("usr.id")
    assert_nil span.get_tag("appsec.events.gem.push.success.track")
    assert_equal({ "api_key.authorization.failure" => 1 }, @appsec_event_calls)
    assert_no_secret span, "user-push-key"
  end

  def assert_no_secret(span, key)
    values = span.tags.values.map(&:to_s)

    refute(values.any? { |value| value.include?(key) || value.include?(Digest::SHA256.hexdigest(key)) })
  end

  def assert_no_push_side_effects
    assert_equal 0, Rubygem.count
    assert_equal 0, Version.count
    assert_nil @api_key.reload.last_accessed_at
    assert_no_enqueued_jobs
    assert_empty ActionMailer::Base.deliveries
  end
end
