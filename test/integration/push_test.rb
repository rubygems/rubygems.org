# frozen_string_literal: true

require "test_helper"

class PushTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    Dir.chdir(Dir.mktmpdir)
    @key = "12345"
    @user = create(:user)
    create(:api_key, owner: @user, key: @key, scopes: %i[push_rubygem])

    stub_request(:get, "https://tuf-repo-cdn.sigstore.dev/10.root.json")
      .to_return(status: 404, body: "", headers: {})
  end

  test "multipart" do
    rubygem = create(:rubygem, name: "sigstore", number: "0.0.1")
    create(:ownership, rubygem: rubygem, user: @user)

    rubygem_trusted_publisher = create(:oidc_rubygem_trusted_publisher, rubygem: rubygem)
    rubygem_trusted_publisher.trusted_publisher.update!(
      repository_owner: "sigstore-conformance",
      repository_name: "extremely-dangerous-public-oidc-beacon",
      workflow_filename: "extremely-dangerous-oidc-beacon.yml"
    )

    @key = "543321"
    create(:api_key, owner: rubygem_trusted_publisher.trusted_publisher, key: @key, scopes: %i[push_rubygem])

    signing_jwt = ["", {
      aud: "sigstore",
      iat: Time.zone.now.to_i - 60,
      exp: Time.zone.now.to_i + 60,
      nbf: Time.zone.now.to_i - 60,
      iss: "sigstore-conformance",
      sub: "sigstore-conformance"
    }.to_json, ""].map { Base64.strict_encode64(it) }.join(".")

    Pusher.any_instance.stubs(:sigstore_signing_jwt).returns(signing_jwt)
    Sigstore::Signer.any_instance.stubs(:sign).returns({})
    bundle = JSON.parse(File.read(gem_file("sigstore-1.0.0.gem.sigstore.json")))

    post api_v1_rubygems_path,
         params: { "gem" => Rack::Test::UploadedFile.new(gem_file("sigstore-1.0.0.gem"), "application/octet-stream"),
                   "attestations" => JSON.dump([bundle]) },
         headers: { "CONTENT_TYPE" => "multipart/mixed", "HTTP_AUTHORIZATION" => @key }

    assert_response :success, response.body

    get info_path("sigstore")
    info_file = response.body

    assert_response :success
    rubygem = Rubygem.find_by!(name: "sigstore")
    existing_version_created_at = Version.find_by!(full_name: "sigstore-0.0.1").created_at.utc.iso8601
    pushed_version = rubygem.versions.find_by!(number: "1.0.0")

    assert_equal <<~INFO, info_file
      ---
      0.0.1 |checksum:b5d4045c3f466fa91fe2cc6abe79232a1a57cdf104f7a26e716e0a1e2789df78,ruby:>= 2.0.0,rubygems:>= 2.6.3,created_at:#{existing_version_created_at}
      1.0.0 |checksum:#{Digest::SHA256.hexdigest File.binread(gem_file('sigstore-1.0.0.gem'))},created_at:#{pushed_version.created_at.utc.iso8601}
    INFO
    assert_equal Digest::MD5.hexdigest(info_file), pushed_version.info_checksum_v2

    get api_v2_rubygem_version_path("sigstore", "1.0.0", format: "json")

    assert_response :success

    assert_equal [["application/vnd.dev.sigstore.bundle.v0.3+json", bundle]], Attestation.pluck(:media_type, :body)

    get api_v1_attestation_path("sigstore-1.0.0", format: "json")

    assert_response :success
    assert_equal [bundle], response.parsed_body
  end

  test "pushing a gem" do
    gem_io = build_gem(new_gemspec("sandworm", "1.0.0", "Gemcutter", "ruby"))

    push_gem gem_io

    assert_response :success
    perform_enqueued_jobs

    get rubygem_path("sandworm")

    assert_response :success
    assert page.has_content?("sandworm")
    assert page.has_content?("1.0.0")
    assert page.has_content?("Pushed by")
    assert page.has_link? "Homepage", href: "http://example.com/sandworm"

    css = %(.gem__users a[alt=#{@user.handle}])

    assert page.has_css?(css, count: 2)

    version = Rubygem.find_by!(name: "sandworm").versions.sole

    assert_equal "published", version.status
    assert_predicate version.published_at, :present?
    sha256 = Digest::SHA256.hexdigest gem_io.string

    assert_equal Digest::MD5.hexdigest(<<~INFO), version.info_checksum_v2
      ---
      1.0.0 |checksum:#{sha256},created_at:#{version.created_at.utc.iso8601}
    INFO
  end

  test "pushing a new gem with organization metadata as an owner" do
    organization = create(:organization, handle: "org-example", owners: [@user])
    spec = new_gemspec("org-first-gem", "1.0.0", "Gemcutter", "ruby") do |s|
      s.metadata["rubygems_organization"] = organization.handle
    end

    push_gem build_gem(spec)

    assert_response :success
    rubygem = Rubygem.find_by!(name: "org-first-gem")

    assert_equal organization, rubygem.organization
    assert_empty rubygem.ownerships
    assert rubygem.owned_by?(@user)
  end

  test "pushing a new gem with organization metadata as an admin" do
    admin = create(:user)
    organization = create(:organization, handle: "org-example", admins: [admin])
    @key = "admin-key"
    create(:api_key, owner: admin, key: @key, scopes: %i[push_rubygem])
    spec = new_gemspec("org-admin-first-gem", "1.0.0", "Gemcutter", "ruby") do |s|
      s.metadata["rubygems_organization"] = organization.handle
    end

    push_gem build_gem(spec)

    assert_response :success
    rubygem = Rubygem.find_by!(name: "org-admin-first-gem")

    assert_equal organization, rubygem.organization
    assert_empty rubygem.ownerships
    assert rubygem.owned_by?(admin)
  end

  test "pushing a new gem with organization metadata as a maintainer is denied" do
    maintainer = create(:user)
    organization = create(:organization, handle: "org-example", maintainers: [maintainer])
    @key = "maintainer-key"
    create(:api_key, owner: maintainer, key: @key, scopes: %i[push_rubygem])
    spec = new_gemspec("org-maintainer-first-gem", "1.0.0", "Gemcutter", "ruby") do |s|
      s.metadata["rubygems_organization"] = organization.handle
    end

    assert_no_difference %w[Rubygem.count Ownership.count Version.count] do
      push_gem build_gem(spec)
    end

    assert_response :forbidden
    assert_equal "You do not have permission to add a gem to organization 'org-example'.", response.body
    assert_nil Rubygem.find_by(name: "org-maintainer-first-gem")
  end

  test "an organization maintainer can push a new version after an owner claims the gem" do
    maintainer = create(:user)
    organization = create(:organization, handle: "org-example", owners: [@user], maintainers: [maintainer])
    spec = new_gemspec("org-followup-gem", "1.0.0", "Gemcutter", "ruby") do |s|
      s.metadata["rubygems_organization"] = organization.handle
    end

    push_gem build_gem(spec)

    assert_response :success

    create(:api_key, owner: maintainer, key: "maintainer-key", scopes: %i[push_rubygem])
    @key = "maintainer-key"
    push_gem build_gem(new_gemspec("org-followup-gem", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success
    rubygem = Rubygem.find_by!(name: "org-followup-gem")

    assert_equal organization, rubygem.organization
    assert_empty rubygem.ownerships
    assert rubygem.versions.indexed.find_by(number: "2.0.0")
  end

  test "push a new version of a gem" do
    rubygem = create(:rubygem, name: "sandworm", number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)

    gem_io = build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    push_gem gem_io

    assert_response :success

    refute_nil RubygemFs.instance.get("gems/sandworm-2.0.0.gem")
    refute_nil RubygemFs.instance.get("quick/Marshal.4.8/sandworm-2.0.0.gemspec.rz")
    checksum_sha256 = rubygem.versions.find_by!(full_name: "sandworm-2.0.0").sha256

    assert_equal({ checksum_sha256:, key: "gems/sandworm-2.0.0.gem",
                   metadata: { "gem" => "sandworm", "version" => "2.0.0", "platform" => "ruby",
                               "surrogate-key" => "gem/sandworm", "sha256" => checksum_sha256 } },
                 RubygemFs.instance.head("gems/sandworm-2.0.0.gem"))

    spec_contents = RubygemFs.instance.get("quick/Marshal.4.8/sandworm-2.0.0.gemspec.rz")

    assert_equal "sandworm-2.0.0", Marshal.load(Zlib.inflate(spec_contents)).full_name # rubocop:disable Security/MarshalLoad
    assert_equal({ checksum_sha256: Digest::SHA256.base64digest(spec_contents), key: "quick/Marshal.4.8/sandworm-2.0.0.gemspec.rz" },
                 RubygemFs.instance.head("quick/Marshal.4.8/sandworm-2.0.0.gemspec.rz"))

    get rubygem_path("sandworm")

    assert_response :success
    assert page.has_content?("sandworm")
    assert page.has_content?("2.0.0")
  end

  test "a held upload stays off the install path" do
    enable_feature(FeatureFlag::STAGED_PUBLISHING)
    rubygem = create(:rubygem, name: "sandworm", number: "1.0.0", owners: [@user], staged_publishing: true)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success
    assert_equal "Gem version sandworm (2.0.0) was pushed and is waiting for approval.", response.body
    version = rubygem.versions.find_by!(number: "2.0.0")

    assert_equal "staged", version.status
    refute_predicate version, :indexed
    assert RubygemFs.instance.get("staged/sandworm-2.0.0.gem")
    assert RubygemFs.instance.get("staged/sandworm-2.0.0.gemspec.rz")
    assert_nil RubygemFs.instance.get("gems/sandworm-2.0.0.gem")
    assert_nil RubygemFs.instance.get("quick/Marshal.4.8/sandworm-2.0.0.gemspec.rz")

    get rubygem_path("sandworm")

    assert_response :success
    versions_html = css_select("[data-testid=gem-versions]").text

    assert_includes versions_html, "1.0.0"
    refute_includes versions_html, "2.0.0"
    refute_includes response.body, "/gems/sandworm/versions/2.0.0"
  end

  test "pushing a fully yanked gem invalidates keys scoped through its previous ownerships" do
    invited_user = create(:user)
    yanked_gem = create(:rubygem, name: "fully-yanked", owners: [@user])
    create(:version, :yanked, rubygem: yanked_gem, number: "0.1.0")
    target_gem = create(:rubygem, name: "target", owners: [@user], number: "0.1.0")
    triggering_ownership = yanked_gem.ownerships.sole
    unconfirmed_ownership = create(:ownership, :unconfirmed, rubygem: yanked_gem, user: invited_user)

    @key = "scoped-key"
    triggering_key = build(:api_key, key: @key, ownership: triggering_ownership, scopes: %i[push_rubygem])
    triggering_key.owner = @user
    triggering_key.save!
    invited_key = "invited-scoped-key"
    other_key = build(:api_key, ownership: unconfirmed_ownership, scopes: %i[push_rubygem])
    other_key.owner = invited_user
    other_key.hashed_key = Digest::SHA256.hexdigest(invited_key)
    other_key.save!

    assert_no_difference -> { target_gem.versions.count }, -> { target_gem.events.count } do
      assert_no_enqueued_jobs do
        push_gem build_gem(new_gemspec(target_gem.name, "1.0.0", "Gemcutter", "ruby"))
      end
    end

    assert_response :forbidden
    assert_nil Version.find_by(full_name: "target-1.0.0")
    assert_nil RubygemFs.instance.get("gems/target-1.0.0.gem")
    assert_nil RubygemFs.instance.get("quick/Marshal.4.8/target-1.0.0.gemspec.rz")

    claimant = create(:user)
    @key = "claimant-key"
    create(:api_key, owner: claimant, key: @key, scopes: %i[push_rubygem])

    push_gem build_gem(new_gemspec(yanked_gem.name, "1.0.0", "Gemcutter", "ruby"))

    assert_response :success
    assert_equal [claimant], yanked_gem.reload.owners

    [triggering_key, other_key].each do |api_key|
      assert_predicate api_key.reload, :soft_deleted?
      assert_nil api_key.api_key_rubygem_scope
    end

    ["scoped-key", invited_key].each do |revoked_key|
      @key = revoked_key

      assert_no_difference -> { target_gem.versions.count }, -> { target_gem.events.count } do
        assert_no_enqueued_jobs do
          push_gem build_gem(new_gemspec(target_gem.name, "1.0.0", "Gemcutter", "ruby"))
        end
      end

      assert_response :forbidden
      assert_equal "An invalid API key cannot be used. Please delete it and create a new one.", response.body
      assert_nil Version.find_by(full_name: "target-1.0.0")
      assert_nil RubygemFs.instance.get("gems/target-1.0.0.gem")
      assert_nil RubygemFs.instance.get("quick/Marshal.4.8/target-1.0.0.gemspec.rz")
    end
  end

  test "an owner pushing to their own fully yanked gem keeps its ownerships and scoped keys" do
    co_owner = create(:user)
    invited_user = create(:user)
    yanked_gem = create(:rubygem, name: "fully-yanked", owners: [@user], maintainers: [co_owner])
    create(:version, :yanked, rubygem: yanked_gem, number: "0.1.0")
    create(:ownership, :unconfirmed, rubygem: yanked_gem, user: invited_user)
    trusted_publisher = create(:oidc_rubygem_trusted_publisher, rubygem: yanked_gem)
    ownerships = yanked_gem.ownerships_including_unconfirmed.order(:id).pluck(:id, :user_id, :role, :confirmed_at)

    @key = "scoped-key"
    owner_key = build(:api_key, key: @key, ownership: yanked_gem.ownerships.find_by!(user: @user), scopes: %i[push_rubygem])
    owner_key.owner = @user
    owner_key.save!
    co_owner_key = build(:api_key, ownership: yanked_gem.ownerships.find_by!(user: co_owner), scopes: %i[push_rubygem])
    co_owner_key.owner = co_owner
    co_owner_key.save!

    push_gem build_gem(new_gemspec(yanked_gem.name, "1.0.0", "Gemcutter", "ruby"))

    assert_response :success
    assert_equal ownerships, yanked_gem.ownerships_including_unconfirmed.order(:id).pluck(:id, :user_id, :role, :confirmed_at)
    assert_equal [trusted_publisher], yanked_gem.oidc_rubygem_trusted_publishers.reload
    assert_empty yanked_gem.events.where(tag: Events::RubygemEvent::OWNER_REMOVED)
    assert_predicate yanked_gem.versions.find_by!(number: "1.0.0"), :indexed?

    [owner_key, co_owner_key].each do |api_key|
      refute_predicate api_key.reload, :soft_deleted?
      assert_equal yanked_gem, api_key.rubygem
    end
  end

  test "pushing a new version of a gem with a trusted publisher" do
    rubygem = create(:rubygem, name: "sandworm", number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)

    rubygem_trusted_publisher = create(:oidc_rubygem_trusted_publisher, rubygem: rubygem)

    @key = "543321"
    create(:api_key, owner: rubygem_trusted_publisher.trusted_publisher, key: @key, scopes: %i[push_rubygem])

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body

    perform_enqueued_jobs
    perform_enqueued_jobs only: ActionMailer::MailDeliveryJob

    email = ActionMailer::Base.deliveries.last

    assert_equal "Gem sandworm (2.0.0) pushed to RubyGems.org", email.subject
    assert_equal [@user.email], email.to
    email_body = Capybara.string(email.body.raw_source)

    email_body.assert_text("Pushed by trusted publisher")
    email_body.assert_text(rubygem_trusted_publisher.trusted_publisher.name)

    assert_event Events::UserEvent::EMAIL_SENT, {
      to: @user.email, from: "no-reply@mailer.rubygems.org", subject: email.subject,
      message_id: email.message_id, mailer: "mailer", action: "gem_pushed"
    }, @user.events.where(tag: Events::UserEvent::EMAIL_SENT).sole

    get rubygem_path("sandworm")

    assert_response :success
    page.assert_text("Pushed by")
    page.assert_selector(:xpath, ".//img[@title=#{rubygem_trusted_publisher.trusted_publisher.name.inspect}]")
  end

  test "pushing a new gem with a pending trusted publisher" do
    pending_trusted_publisher = create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: @user)

    @key = "543321"
    api_key = create(:api_key, owner: pending_trusted_publisher.trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: @user)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success

    get rubygem_path("sandworm")

    assert_response :success
    page.assert_text("Pushed by")
    page.assert_selector(:xpath, ".//img[@title=#{pending_trusted_publisher.trusted_publisher.name.inspect}]")

    rubygem = Rubygem.find_by!(name: "sandworm")

    assert rubygem.owned_by?(@user)
    assert rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: pending_trusted_publisher.trusted_publisher)
  end

  test "pushing a new gem with a pending trusted publisher and organization metadata" do
    organization = create(:organization, handle: "org-example", owners: [@user])
    pending_trusted_publisher = create(:oidc_pending_trusted_publisher, rubygem_name: "org-trusted-gem", user: @user)
    @key = "trusted-org-key"
    api_key = create(:api_key, owner: pending_trusted_publisher.trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: @user)
    spec = new_gemspec("org-trusted-gem", "1.0.0", "Gemcutter", "ruby") do |s|
      s.metadata["rubygems_organization"] = organization.handle
    end

    push_gem build_gem(spec)

    assert_response :success
    rubygem = Rubygem.find_by!(name: "org-trusted-gem")

    assert_equal organization, rubygem.organization
    assert_empty rubygem.ownerships
    assert rubygem.owned_by?(@user)
    assert rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: pending_trusted_publisher.trusted_publisher)
  end

  test "pushing a new gem with a pending trusted publisher case insensitive" do
    pending_trusted_publisher = create(:oidc_pending_trusted_publisher, rubygem_name: "SaNdWoRm", user: @user)

    @key = "543321"
    api_key = create(:api_key, owner: pending_trusted_publisher.trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: @user)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success

    get rubygem_path("sandworm")

    assert_response :success
    page.assert_text("Pushed by")
    page.assert_selector(:xpath, ".//img[@title=#{pending_trusted_publisher.trusted_publisher.name.inspect}]")

    rubygem = Rubygem.find_by!(name: "sandworm")

    assert rubygem.owned_by?(@user)
    assert rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: pending_trusted_publisher.trusted_publisher)
  end

  test "pushing a new gem with a pending trusted publisher but no asserted owner is rejected" do
    pending_trusted_publisher = create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: @user)

    @key = "543321"
    create(:api_key, owner: pending_trusted_publisher.trusted_publisher, key: @key, scopes: %i[push_rubygem])

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :forbidden
    assert_match(/declares which RubyGems.org account will own it/, response.body)
    assert_nil Rubygem.find_by(name: "sandworm")
  end

  test "pushing a new gem ignores a pending trusted publisher registered by another account" do
    attacker = create(:user)
    trusted_publisher = create(:oidc_trusted_publisher_github_action)
    create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: attacker, trusted_publisher: trusted_publisher)

    @key = "543321"
    api_key = create(:api_key, owner: trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: @user)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :forbidden
    assert_nil Rubygem.find_by(name: "sandworm")
    assert_empty attacker.rubygems
  end

  test "pushing a new gem with an expired pending trusted publisher is rejected" do
    pending_trusted_publisher = create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: @user, expires_at: 5.minutes.ago)

    @key = "543321"
    api_key = create(:api_key, owner: pending_trusted_publisher.trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: @user)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :forbidden
    assert_match(/You are not allowed to push this gem/, response.body)
    assert_nil Rubygem.find_by(name: "sandworm")
  end

  test "pushing a new gem uses the asserted owner's pending trusted publisher when several accounts claim the name" do
    attacker = create(:user)
    trusted_publisher = create(:oidc_trusted_publisher_github_action)
    create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: attacker, trusted_publisher: trusted_publisher)
    create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: @user, trusted_publisher: trusted_publisher)

    @key = "543321"
    api_key = create(:api_key, owner: trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: @user)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success

    rubygem = Rubygem.find_by!(name: "sandworm")

    assert rubygem.owned_by?(@user)
    refute rubygem.owned_by?(attacker)
    assert rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: trusted_publisher)
  end

  # Anyone can create the environment-specific publisher record (via a pending claim for an
  # unrelated name, then deleting it), and token exchange prefers it over the environment-less one.
  def squat_environment_publisher(trusted_publisher, environment:)
    squatted = create(:oidc_trusted_publisher_github_action,
      repository_owner: trusted_publisher.repository_owner, repository_name: trusted_publisher.repository_name,
      repository_owner_id: trusted_publisher.repository_owner_id, workflow_filename: trusted_publisher.workflow_filename,
      environment:)
    create(:oidc_pending_trusted_publisher, rubygem_name: "unrelated", user: create(:user), trusted_publisher: squatted).destroy!

    assert_equal squatted, OIDC::TrustedPublisher::GitHubAction.for_claims(
      repository: trusted_publisher.repository, repository_owner_id: trusted_publisher.repository_owner_id,
      job_workflow_ref: "#{trusted_publisher.repository}/#{trusted_publisher.workflow_slug}@refs/heads/main",
      environment:
    )
    squatted
  end

  test "pushing a new version with a key issued to an environment-specific publisher another account created" do
    rubygem = create(:rubygem, name: "sandworm", number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)
    trusted_publisher = create(:oidc_rubygem_trusted_publisher, rubygem: rubygem).trusted_publisher
    squatted = squat_environment_publisher(trusted_publisher, environment: "production")

    @key = "543321"
    api_key = create(:api_key, owner: squatted, key: @key, scopes: %i[push_rubygem])

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body

    version = rubygem.versions.find_by!(number: "2.0.0")

    assert_predicate version, :indexed?
    assert_equal api_key, version.pusher_api_key
    refute rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: squatted)
  end

  test "pushing a new gem with a key issued to an environment-specific publisher another account created" do
    pending_trusted_publisher = create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: @user)
    trusted_publisher = pending_trusted_publisher.trusted_publisher
    squatted = squat_environment_publisher(trusted_publisher, environment: "production")

    @key = "543321"
    api_key = create(:api_key, owner: squatted, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: @user)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body

    rubygem = Rubygem.find_by!(name: "sandworm")

    assert_equal [@user], rubygem.owners
    # the gem is bound to the publisher the owner registered, not to the squatted record
    assert_equal [trusted_publisher], rubygem.oidc_rubygem_trusted_publishers.map(&:trusted_publisher)
  end

  test "pushing a new gem prefers the pending trusted publisher on the key's own publisher" do
    trusted_publisher = create(:oidc_trusted_publisher_github_action)
    production = create(:oidc_trusted_publisher_github_action,
      repository_owner: trusted_publisher.repository_owner, repository_name: trusted_publisher.repository_name,
      repository_owner_id: trusted_publisher.repository_owner_id, workflow_filename: trusted_publisher.workflow_filename,
      environment: "production")
    create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: @user, trusted_publisher: trusted_publisher)
    create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: @user, trusted_publisher: production)

    @key = "543321"
    api_key = create(:api_key, owner: production, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: @user)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body

    rubygem = Rubygem.find_by!(name: "sandworm")

    assert_equal [@user], rubygem.owners
    assert_equal [production], rubygem.oidc_rubygem_trusted_publishers.map(&:trusted_publisher)
  end

  test "pushing a new version with a key issued to the environment-less publisher of a gem bound to an environment is rejected" do
    rubygem = create(:rubygem, name: "sandworm", number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)
    production = create(:oidc_trusted_publisher_github_action, environment: "production")
    create(:oidc_rubygem_trusted_publisher, rubygem: rubygem, trusted_publisher: production)
    environment_less = create(:oidc_trusted_publisher_github_action,
      repository_owner: production.repository_owner, repository_name: production.repository_name,
      repository_owner_id: production.repository_owner_id, workflow_filename: production.workflow_filename)

    @key = "543321"
    create(:api_key, owner: environment_less, key: @key, scopes: %i[push_rubygem])

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :forbidden
    assert_match(/You are not allowed to push this gem/, response.body)
    assert_nil rubygem.versions.find_by(number: "2.0.0")
  end

  test "pushing a new gem with a key issued to the environment-less publisher ignores a claim on an environment-specific one" do
    production = create(:oidc_trusted_publisher_github_action, environment: "production")
    create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: @user, trusted_publisher: production)
    environment_less = create(:oidc_trusted_publisher_github_action,
      repository_owner: production.repository_owner, repository_name: production.repository_name,
      repository_owner_id: production.repository_owner_id, workflow_filename: production.workflow_filename)

    @key = "543321"
    api_key = create(:api_key, owner: environment_less, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: @user)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :forbidden
    assert_nil Rubygem.find_by(name: "sandworm")
  end

  test "pushing a new version of an all-yanked gem with a bound trusted publisher keeps existing ownership when no owner is asserted" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:version, :yanked, rubygem: rubygem, number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)
    rubygem_trusted_publisher = create(:oidc_rubygem_trusted_publisher, rubygem: rubygem)
    trusted_publisher = rubygem_trusted_publisher.trusted_publisher
    create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: @user, trusted_publisher: trusted_publisher)

    @key = "543321"
    create(:api_key, owner: trusted_publisher, key: @key, scopes: %i[push_rubygem])
    # no id token record: the workflow did not assert an owner at token exchange

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body

    assert_equal [@user], rubygem.reload.owners
    assert rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: trusted_publisher)
    assert_predicate rubygem.versions.find_by!(number: "2.0.0"), :indexed?
  end

  test "pushing a new version of an all-yanked gem with a bound trusted publisher keeps existing ownership when the asserted owner has no claim" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:version, :yanked, rubygem: rubygem, number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)
    rubygem_trusted_publisher = create(:oidc_rubygem_trusted_publisher, rubygem: rubygem)
    trusted_publisher = rubygem_trusted_publisher.trusted_publisher

    @key = "543321"
    api_key = create(:api_key, owner: trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: create(:user))

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body

    assert_equal [@user], rubygem.reload.owners
    assert rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: trusted_publisher)
  end

  test "pushing a new version of an all-yanked gem with a bound trusted publisher keeps existing ownership despite a pending claim" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:version, :yanked, rubygem: rubygem, number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)
    rubygem_trusted_publisher = create(:oidc_rubygem_trusted_publisher, rubygem: rubygem)
    trusted_publisher = rubygem_trusted_publisher.trusted_publisher
    claimant = create(:user)
    create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: claimant, trusted_publisher: trusted_publisher)

    @key = "543321"
    api_key = create(:api_key, owner: trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: claimant)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body

    rubygem.reload

    assert_equal [@user], rubygem.owners
    refute rubygem.owned_by?(claimant)
    assert rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: trusted_publisher)
    assert_predicate rubygem.versions.find_by!(number: "2.0.0"), :indexed?
  end

  test "a bound trusted publisher cannot replace owners of a protected all-yanked gem" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:version, :yanked, rubygem: rubygem, number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)
    trusted_publisher = create(:oidc_rubygem_trusted_publisher, rubygem: rubygem).trusted_publisher
    claimant = create(:user)
    rubygem.update_columns(created_at: 30.days.ago + 1.hour, updated_at: 30.days.ago + 1.hour)

    assert_predicate rubygem, :pushable?
    claim = create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: claimant,
      trusted_publisher: trusted_publisher, expires_at: 12.hours.from_now)
    travel 2.hours

    refute_predicate rubygem, :pushable?
    assert OIDC::PendingTrustedPublisher.unexpired.exists?(id: claim.id)

    @key = "543321"
    api_key = create(:api_key, owner: trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: claimant)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body
    assert_equal [@user], rubygem.reload.owners
    refute rubygem.owned_by?(claimant)
    assert_equal [trusted_publisher], rubygem.oidc_rubygem_trusted_publishers.map(&:trusted_publisher)
    assert_predicate rubygem.versions.find_by!(number: "2.0.0"), :indexed?
  end

  test "a bound trusted publisher can re-establish ownership of a protected ownerless gem" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:version, :yanked, rubygem: rubygem, number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)
    binding = create(:oidc_rubygem_trusted_publisher, rubygem: rubygem)
    claimant = create(:user)
    rubygem.update_columns(created_at: 30.days.ago + 1.hour, updated_at: 30.days.ago + 1.hour)

    assert_predicate rubygem, :pushable?
    claim = create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: claimant,
      trusted_publisher: binding.trusted_publisher, expires_at: 12.hours.from_now)
    @user.destroy!
    travel 2.hours

    refute_predicate rubygem, :pushable?
    assert_predicate rubygem, :unowned?
    assert OIDC::PendingTrustedPublisher.unexpired.exists?(id: claim.id)

    @key = "543321"
    api_key = create(:api_key, owner: binding.trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: claimant)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body
    assert_equal [claimant], rubygem.reload.owners
    assert_equal [binding], rubygem.oidc_rubygem_trusted_publishers.to_a
    assert_predicate rubygem.versions.find_by!(number: "2.0.0"), :indexed?
  end

  test "pushing a new version of an all-yanked gem with an unbound trusted publisher transfers ownership to the asserted owner's claim" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:version, :yanked, rubygem: rubygem, number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)
    trusted_publisher = create(:oidc_trusted_publisher_github_action)
    claimant = create(:user)
    create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: claimant, trusted_publisher: trusted_publisher)

    @key = "543321"
    api_key = create(:api_key, owner: trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: claimant)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body

    rubygem.reload

    assert_equal [claimant], rubygem.owners
    refute rubygem.owned_by?(@user)
    assert rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: trusted_publisher)
  end

  test "a trusted publisher push to an ownerless all-yanked gem without an asserted owner is rejected without side effects" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:version, :yanked, rubygem: rubygem, number: "1.0.0")
    rubygem_trusted_publisher = create(:oidc_rubygem_trusted_publisher, rubygem: rubygem)
    trusted_publisher = rubygem_trusted_publisher.trusted_publisher

    @key = "543321"
    create(:api_key, owner: trusted_publisher, key: @key, scopes: %i[push_rubygem])

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :forbidden
    assert_match(/declares which RubyGems.org account will own it/, response.body)
    rubygem.reload

    assert_nil rubygem.versions.find_by(number: "2.0.0")
    assert_empty rubygem.owners
    assert rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: trusted_publisher)
  end

  test "a trusted publisher push to an ownerless all-yanked gem without a matching claim is rejected without side effects" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:version, :yanked, rubygem: rubygem, number: "1.0.0")
    rubygem_trusted_publisher = create(:oidc_rubygem_trusted_publisher, rubygem: rubygem)
    trusted_publisher = rubygem_trusted_publisher.trusted_publisher

    @key = "543321"
    api_key = create(:api_key, owner: trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: create(:user))

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :not_found
    assert_match(/No pending publisher found/, response.body)
    rubygem.reload

    assert_nil rubygem.versions.find_by(number: "2.0.0")
    assert_empty rubygem.owners
    assert rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: trusted_publisher)
  end

  test "a push that fails while re-establishing ownership rolls back completely" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:version, :yanked, rubygem: rubygem, number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: @user)
    trusted_publisher = create(:oidc_trusted_publisher_github_action)
    claimant = create(:user)
    create(:oidc_pending_trusted_publisher, rubygem_name: "sandworm", user: claimant, trusted_publisher: trusted_publisher)

    @key = "543321"
    api_key = create(:api_key, owner: trusted_publisher, key: @key, scopes: %i[push_rubygem])
    create(:oidc_trusted_publisher_id_token, api_key:, asserted_owner: claimant)

    Rubygem.any_instance.stubs(:create_ownership).raises(ActiveRecord::RecordInvalid.new(Ownership.new))

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :forbidden
    rubygem.reload

    assert_equal [@user], rubygem.owners
    refute rubygem.oidc_rubygem_trusted_publishers.exists?(trusted_publisher: trusted_publisher)
    assert_nil rubygem.versions.find_by(number: "2.0.0")
  end

  test "pushing a new version of an all-yanked gem with a user key makes the pusher the owner" do
    other_user = create(:user)
    rubygem = create(:rubygem, name: "sandworm")
    create(:version, :yanked, rubygem: rubygem, number: "1.0.0")
    create(:ownership, rubygem: rubygem, user: other_user)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success, response.body

    assert_equal [@user], rubygem.reload.owners
  end

  test "pushing a gem with a known dependency" do
    rubygem = create(:rubygem, name: "crysknife", number: "1.0.0")

    push_gem build_gem(new_gemspec("sandworm", "1.0.0", "Gemcutter", "ruby") { |s|
      s.add_runtime_dependency(rubygem.name, "> 0")
    })

    assert_response :success

    get rubygem_version_dependencies_path("sandworm", "1.0.0")

    assert_response :success
    assert page.has_content?("crysknife")
    assert page.has_content?("> 0")
  end

  test "pushing a gem with an unknown dependency" do
    push_gem build_gem(new_gemspec("sandworm", "1.0.0", "Gemcutter", "ruby") { |s|
      s.add_runtime_dependency("mauddib", "> 1")
    })

    assert_response :success

    get rubygem_version_dependencies_path("sandworm", "1.0.0")

    assert_response :success
    assert page.has_content?("mauddib")
    assert page.has_content?("> 1")
  end

  test "pushing a gem with a new platform for the same version" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:ownership, rubygem: rubygem, user: @user)
    create(:version, number: "1.0.0", platform: "ruby", rubygem: rubygem)
    create(:version, number: "1.0.0", platform: "java", rubygem: rubygem)

    push_gem build_gem(new_gemspec("sandworm", "1.0.0", "Gemcutter", "ruby") { |s|
      s.platform = "universal-darwin-19"
    })

    assert_response :success

    version = rubygem.versions.find_by!(number: "1.0.0", platform: "universal-darwin-19")

    assert_equal "universal-darwin-19", version.platform
    assert_equal "sandworm-1.0.0-universal-darwin-19", version.full_name
    assert_equal "sandworm-1.0.0-universal-darwin-19", version.gem_full_name
  end

  test "pushing a gem with a new original platform for the same version and platform" do
    rubygem = create(:rubygem, name: "sandworm")
    create(:ownership, rubygem: rubygem, user: @user)
    create(:version, number: "1.0.0", platform: "universal-darwin-19", rubygem: rubygem)

    push_gem build_gem(new_gemspec("sandworm", "1.0.0", "Gemcutter", "ruby") { |s|
      s.platform = "universal-darwin19"
    })

    assert_response :forbidden
    assert_equal "There was a problem saving your gem: " \
                 "Gem full name sandworm-1.0.0-universal-darwin-19 already exists" \
                 ", A version already exists with this number and resolved platform [\"universal-darwin-19\"]",
                 response.body
  end

  test "pushing a signed gem" do
    push_gem gem_file("valid_signature-0.0.0.gem", &:path)

    assert_response :success

    get rubygem_path("valid_signature")

    assert_response :success

    assert page.has_content?("Signature validity period")
    assert page.has_content?("August 31, 2021")
    assert page.has_content?("August 07, 2121")
    refute page.has_content?("(expired)")

    travel_to Time.zone.local(2121, 8, 8)
    get rubygem_path("valid_signature")

    assert page.has_content?("(expired)")
  end

  test "push errors bubble out" do
    push_gem Rails.root.join("test", "gems", "bad-characters-1.0.0.gem")

    assert_response :unprocessable_content
    assert_match(/cannot process this gem/, response.body)
    assert_nil RubygemFs.instance.get("gems/bad-characters-1.0.0.gem")
    assert_nil RubygemFs.instance.get("quick/Marshal.4.8/bad-characters-1.0.0.gemspec.rz")
  end

  test "push errors don't save files" do
    gem_io = build_gem(new_gemspec("sandworm", "1.0.0", "Gemcutter", "ruby"))

    assert_nil Rubygem.find_by(name: "sandworm")

    # Error on empty authors now happens in a different place,
    # but test what would happen if marshal dumping failed
    Gem::Specification.any_instance.stubs(:_dump).raises(NoMethodError)
    push_gem gem_io

    assert_response :unprocessable_content
    assert_match(/Please try rebuilding it and installing it locally to make sure it's valid./, response.body)

    assert_nil Rubygem.find_by(name: "sandworm")
    assert_nil Version.find_by(full_name: "sandworm-1.0.0")
    assert_nil RubygemFs.instance.get("gems/sandworm-1.0.0.gem")
    assert_nil RubygemFs.instance.get("quick/Marshal.4.8/sandworm-1.0.0.gemspec.rz")
  end

  test "republish a yanked version" do
    rubygem = create(:rubygem, name: "sandworm", owners: [@user])
    version = create(:version, number: "1.0.0", rubygem: rubygem)
    create(:deletion, version:)

    push_gem build_gem(new_gemspec("sandworm", "1.0.0", "Gemcutter", "ruby"))

    assert_response :conflict
    assert_match(/A yanked version already exists \(sandworm-1.0.0\)/, response.body)
  end

  test "republish a yanked version by a different owner" do
    rubygem = create(:rubygem, name: "sandworm")
    version = create(:version, number: "1.0.0", rubygem: rubygem)
    create(:deletion, version:)

    push_gem build_gem(new_gemspec("sandworm", "1.0.0", "Gemcutter", "ruby"))

    assert_response :conflict
    assert_match(/A yanked version pushed by a previous owner of this gem already exists \(sandworm-1.0.0\)/, response.body)
  end

  test "republish an indexed version" do
    gem_io = build_gem(new_gemspec("sandworm", "1.0.0", "Gemcutter", "ruby"))

    push_gem gem_io

    assert_response :success

    assert_enqueued_jobs 0 do
      push_gem gem_io
    end

    assert_response :success
    assert_equal("Gem was already pushed: sandworm (1.0.0)", response.body)
  end

  test "republish a version where the gem is un-indexed but not yanked" do
    gem_io = build_gem(new_gemspec("sandworm", "1.0.0", "Gemcutter", "ruby"))

    Pusher.any_instance.stubs(:after_write)

    push_gem gem_io

    Pusher.any_instance.unstub(:after_write)

    assert_enqueued_jobs 0 do
      push_gem gem_io
    end

    assert_response :conflict
    assert_equal(
      "It appears that sandworm-1.0.0 did not finish pushing.\n" \
      "Please contact support@rubygems.org for assistance if you pushed this gem more than a minute ago.",
      response.body
    )
  end

  test "publishing a gem with ceritifcate but not signatures" do
    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby") { |s|
      s.cert_chain = [File.read(File.expand_path("../certs/chain.pem", __dir__))]
    })

    assert_response :unprocessable_content
    assert_match(/Cert chain provided, but no signatures found/, response.body)
  end

  test "publishing a gem with an invalid homepage" do
    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby") { |s|
      s.homepage = "not a valid url"
    })

    assert_response :unprocessable_content
    assert_match(/is not.*URI/, response.body)
  end

  setup do
    @act = ENV["HOOK_RELAY_ACCOUNT_ID"]
    @id = ENV["HOOK_RELAY_HOOK_ID"]
    ENV["HOOK_RELAY_ACCOUNT_ID"] = "act"
    ENV["HOOK_RELAY_HOOK_ID"] = "id"
  end

  teardown do
    ENV["HOOK_RELAY_ACCOUNT_ID"] = @act
    ENV["HOOK_RELAY_HOOK_ID"] = @id
  end

  test "publishing a gem with webhook subscribers" do
    hook = create(:global_web_hook)

    push_gem build_gem(new_gemspec("sandworm", "2.0.0", "Gemcutter", "ruby"))

    assert_response :success

    stub_request(:post, "https://api.hookrelay.dev/hooks/act/id/webhook_id-#{hook.id}").with(
      headers: {
        "Content-Type" => "application/json",
        "HR_TARGET_URL" => hook.url,
        "HR_MAX_ATTEMPTS" => "3"
      }
    ).and_return(status: 200, body: { id: :id123 }.to_json)
    perform_enqueued_jobs only: NotifyWebHookJob

    assert_predicate hook.reload.failure_count, :zero?

    post hook_relay_report_api_v1_web_hooks_path,
      params: {
        attempts: 3,
        account_id: "act",
        hook_id: "id",
        id: "01GTE93BNWPD0VF0V4QCJ7NDSF",
        created_at: "2023-03-01T09:47:18Z",
        request: {
          body: "{}",
            headers: {
              Authorization: "51bf53d06ac382585b83e6f3241c950710ee53368e948ac309b7869c974338e9",
                "User-Agent": "rest-client/2.1.0 (darwin22 arm64) ruby/3.2.1p31",
                Accept: "*/*",
                "Content-Type": "application/json"
            },
            target_url: "https://example.com/rubygem0"
        },
        report_url: "https://rubygems.org/api/v1/web_hooks/hook_relay_report",
        max_attempts: 3,
        status: "success",
        last_attempted_at: "2023-03-01T09:50:31+00:00",
        stream: "hook:act:id:webhook_id-#{hook.id}",
        completed_at: "2023-03-01T09:50:31+00:00"
      },
      as: :json

    assert_response :success
    perform_enqueued_jobs only: HookRelayReportJob

    assert_predicate hook.reload.failure_count, :zero?
    assert_equal 1, hook.successes_since_last_failure
    assert_equal 0, hook.failures_since_last_success
    assert_equal "2023-03-01T09:50:31+00:00".to_datetime, hook.last_success

    post hook_relay_report_api_v1_web_hooks_path,
      params: {
        attempts: 3,
        account_id: "act",
        hook_id: "id",
        id: "01GTE93BNWPD0VF0V4QCJ7NDSF",
        created_at: "2023-03-01T09:47:18Z",
        request: {
          body: "{}",
            headers: {
              Authorization: "51bf53d06ac382585b83e6f3241c950710ee53368e948ac309b7869c974338e9",
                "User-Agent": "rest-client/2.1.0 (darwin22 arm64) ruby/3.2.1p31",
                Accept: "*/*",
                "Content-Type": "application/json"
            },
            target_url: "https://example.com/rubygem0"
        },
        report_url: "https://rubygems.org/api/v1/web_hooks/hook_relay_report",
        max_attempts: 3,
        status: "failure",
        last_attempted_at: "2023-03-01T09:50:31+00:00",
        stream: "hook:act:id:webhook_id-#{hook.id}",
        failure_reason: "Exhausted attempts",
        completed_at: "2023-03-01T09:51:31+00:00"
      },
      as: :json

    assert_response :success
    perform_enqueued_jobs only: HookRelayReportJob

    assert_equal 1, hook.reload.failure_count
    assert_equal 0, hook.successes_since_last_failure
    assert_equal 1, hook.failures_since_last_success
    assert_equal "2023-03-01T09:50:31+00:00".to_datetime, hook.last_success
    assert_equal "2023-03-01T09:51:31+00:00".to_datetime, hook.last_failure
  end

  context "with specially crafted gemspecs" do
    should "not allow overwriting gem with -\\d in name" do
      create(:version, number: "2.0", rubygem: create(:rubygem, name: "book-2"))

      build_gem_raw(file_name: "malicious.gem", spec: <<~YAML)
        --- !ruby/hash-with-ivars:Gem::Specification
        ivars:
          '@name': book
          '@version': '2-2.0'
          '@platform': 'not_ruby'
          '@original_platform': 'not-ruby'
          '@new_platform': ruby
          '@summary': 'malicious'
          '@authors': [test@rubygems-test.org]
      YAML

      push_gem "malicious.gem"

      aggregate_assertions "should fail to push" do
        assert_response :unprocessable_content

        assert_nil Rubygem.find_by(name: "book")
        assert_nil RubygemFs.instance.get("gems/book-2-2.0.gem")
        assert_nil RubygemFs.instance.get("quick/Marshal.4.8/book-2-2.0.gemspec.rz")
      end
    end

    should "not allow overwriting platform gem" do
      create(:version, number: "2.0", platform: "universal-darwin-19", rubygem: create(:rubygem, name: "book"))

      build_gem_raw(file_name: "malicious.gem", spec: <<~YAML)
        --- !ruby/hash-with-ivars:Gem::Specification
        ivars:
          '@name': book-2.0-universal-darwin
          '@version': '19'
          '@platform': 'not_ruby'
          '@original_platform': 'not-ruby'
          '@new_platform': ruby
          '@summary': 'malicious'
          '@authors': [test@rubygems-test.org]
      YAML

      push_gem "malicious.gem"

      aggregate_assertions "should fail to push" do
        assert_response :unprocessable_content

        assert_nil Rubygem.find_by(name: "book-2.0-universal-darwin")
        assert_nil RubygemFs.instance.get("gems/book-2.0-universal-darwin-19.gem")
        assert_nil RubygemFs.instance.get("quick/Marshal.4.8/book-2.0-universal-darwin-19.gemspec.rz")
      end
    end

    context "does not allow pushing a gem where the file name does not match the version full_name" do
      should "fail when original platform is a ruby Gem::Platform" do
        build_gem_raw(file_name: "malicious.gem", spec: <<~YAML)
          --- !ruby/object:Gem::Specification
          specification_version: 100
          name: book
          version: '1'
          platform: !ruby/object:Gem::Platform
            os: ruby
          summary: 'malicious'
          authors: [test@rubygems-test.org]
        YAML
        push_gem "malicious.gem"

        aggregate_assertions "should fail to push" do
          assert_response :unprocessable_content

          assert_nil Rubygem.find_by(name: "book")
          assert_nil RubygemFs.instance.get("gems/book-1-ruby.gem")
          assert_nil RubygemFs.instance.get("quick/Marshal.4.8/book-1-ruby.gemspec.rz")
        end
      end

      should "fail when original platform is an array that resolves to a platform of ruby" do
        build_gem_raw(file_name: "malicious.gem", spec: <<~YAML)
          --- !ruby/object:Gem::Specification
          specification_version: 100
          name: book
          version: '1'
          platform: [ruby]
          summary: 'malicious'
          authors: [test@rubygems-test.org]
        YAML
        push_gem "malicious.gem"

        assert_response :unprocessable_content
      end
    end

    should "fail fast when spec.name is not a string" do
      build_gem_raw(file_name: "malicious.gem", spec: <<~YAML)
        --- !ruby/object:Gem::Specification
        name: !ruby/object:Gem::Version
          version: []
        version: '1'
        summary: 'malicious'
        authors: [test@rubygems-test.org]
      YAML
      push_gem "malicious.gem"

      assert_response :unprocessable_content
    end

    should "fail when spec.platform is invalid" do
      build_gem_raw(file_name: "malicious.gem", spec: <<~YAML)
        --- !ruby/hash-with-ivars:Gem::Specification
        ivars:
          '@name': book
          '@version': '1'
          '@new_platform': !ruby/object:Gem::Platform
            os: "../../../../../etc/passwd"
          '@original_platform': ruby
          '@summary': 'malicious'
          '@authors': [test@rubygems-test.org]
      YAML
      push_gem "malicious.gem"

      assert_response :unprocessable_content
    end

    should "fail when spec.date cannot Marshal.dump" do
      build_gem_raw(file_name: "malicious.gem", spec: <<~YAML)
        --- !ruby/object:Gem::Specification
        specification_version: 100
        name: book
        version: '1'
        platform: ruby
        summary: 'malicious'
        authors: [test@rubygems-test.org]
        date: !ruby/object:Time
          a: 1
      YAML

      capture_io do
        push_gem "malicious.gem"
      end

      assert_response :unprocessable_content
    end
  end

  def push_gem(gem)
    data = gem.respond_to?(:string) ? gem.string : File.read(gem)
    post api_v1_rubygems_path,
      env: { "RAW_POST_DATA" => data },
      headers: { "CONTENT_TYPE" => "application/octet-stream",
                 "HTTP_AUTHORIZATION" => @key }
  end

  teardown do
    RubygemFs.mock!
    Dir.chdir(Rails.root)
  end

  make_my_diffs_pretty!
end
