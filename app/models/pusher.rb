# frozen_string_literal: true

require "digest/sha2"
require "gem_validator"

# The whole push pipeline in one class; splitting it would separate authorization from the mutations it guards.
class Pusher # rubocop:disable Metrics/ClassLength
  include TraceTagger
  include SemanticLogger::Loggable

  attr_reader :api_key, :spec, :spec_contents, :message, :code, :rubygem, :body, :version, :version_id, :size, :attestations

  delegate :owner, to: :api_key

  def initialize(api_key, body, request: nil, attestations: nil)
    @api_key = api_key
    @scoped_rubygem = api_key.rubygem

    @body = StringIO.new(body.read)
    @attestations = attestations

    @size = @body.size
    @request = request
  end

  def process
    trace("gemcutter.pusher.process", tags: { "gemcutter.api_key.owner" => owner.to_gid }) do
      pull_spec &&
        find &&
        authorize &&
        verify_gem_scope &&
        verify_mfa_requirement &&
        validate &&
        save
    end
  end

  def authorize
    return notify_reserved if rubygem.reserved_name?

    if rubygem.pushable? && (api_key.user? || pending_trusted_publisher)
      return authorize_organization_new_gem_claim if rubygem.new_record? && organization_handle_from_spec.present?

      return true
    end

    return true if owner.owns_gem?(rubygem)
    return notify_missing_pending_owner if missing_pending_owner?

    notify_unauthorized
  end

  def verify_gem_scope
    return true unless @scoped_rubygem && rubygem != @scoped_rubygem

    notify("This API key cannot perform the specified action on this gem.", 403)
  end

  def verify_mfa_requirement
    (!api_key.user? || owner.mfa_enabled?) || !(version_mfa_required? || rubygem.metadata_mfa_required?) ||
      notify("Rubygem requires owners to enable MFA. You must enable MFA before pushing new version.", 403)
  end

  def validate
    unless validate_signature_exists?
      return notify("There was a problem saving your gem: \nYou have added cert_chain in gemspec but signature was empty", 403)
    end

    return notify("There was a problem saving your gem: #{rubygem.all_errors(version)}", 403) unless rubygem.valid? && version.valid?

    unless uploaded_spec_matches_version?
      return notify("There was a problem saving your gem: the uploaded spec has malformed platform attributes", 409)
    end

    return unless verify_sigstore

    true
  end

  def save
    # Restructured so that if we fail to write the gem (ie, s3 is down)
    # can clean things up well.
    unless update
      return false if message
      return notify("There was a problem saving your gem: #{rubygem.all_errors(version)}", 403)
    end
    trace("gemcutter.pusher.write_gem") do
      write_gem @body, @spec_contents
    end
  rescue ArgumentError => e
    @version&.destroy
    Rails.error.report(e, handled: true)
    notify("There was a problem saving your gem. #{e}", 400)
  rescue StandardError => e
    destroy_failed_push
    Rails.error.report(e, handled: true)
    notify("There was a problem saving your gem. Please try again.", 500)
  else
    after_write
    if version.staged?
      notify("Gem version #{version.to_title} was pushed and is waiting for approval.", 200)
    else
      notify("Successfully registered gem: #{version.to_title}", 200)
    end
    true
  end

  def pull_spec
    package = GemValidator::Package.validate(body, gem_security_policy)

    @spec = package.spec
    @files = package.files
    validate_spec && serialize_spec
  rescue GemValidator::Package::InvalidGemspec => e
    notify_invalid_gemspec(e)
  rescue GemValidator::Error, Gem::Exception, Psych::DisallowedClass, ArgumentError => e
    notify_gem_processing_error(e)
  rescue StandardError
    notify_gem_processing_error
  end

  def find # rubocop:disable Metrics/AbcSize, Metrics/MethodLength
    name = spec.name.to_s
    set_tag "gemcutter.rubygem.name", name

    @rubygem = Rubygem.name_is(name).first || Rubygem.new(name: name)
    @rubygem.pushed_by = owner

    sha256 = Digest::SHA2.base64digest(body.string)
    spec_sha256 = Digest::SHA2.base64digest(spec_contents)

    ruby_abi =
      if FeatureFlag.enabled?(FeatureFlag::CONTENT_ADDRESSABLE_GEM_PUSHES, api_key.user)
        Version.ruby_abi_for(spec.original_platform.to_s, spec.required_ruby_version.to_s)
      end

    version = @rubygem.versions
      .create_with(indexed: false, cert_chain: spec.cert_chain)
      .find_or_initialize_by(
        number: spec.version.to_s,
        platform: spec.original_platform.to_s,
        gem_platform: spec.platform.to_s,
        ruby_abi: ruby_abi,
        size: size,
        sha256: sha256,
        spec_sha256: spec_sha256,
        pusher: api_key.user,
        pusher_api_key: api_key
      )

    version.required_ruby_version = spec.required_ruby_version.to_s
    version.required_rubygems_version = spec.required_rubygems_version.to_s
    unless @rubygem.new_record?
      # Return success for idempotent pushes
      return notify("Gem was already pushed: #{version.to_title}", 200) if version.indexed?

      # If the gem is yanked, we can't repush it
      # Additionally, we don't allow overwriting existing versions
      if (existing = @rubygem.versions.find_by(number: version.number, platform: version.platform, ruby_abi: version.ruby_abi))
        return republish_notification(existing, version)
      end

      if @rubygem.name != name && @rubygem.indexed_versions?
        return notify("Unable to change case of gem name with indexed versions\n" \
                      "Please delete all versions first with `gem yank`.", 409)
      end
    end

    assign_new_version_status(version)

    # Update the name to reflect a valid case change
    @rubygem.name = name
    @version = version

    set_tags "gemcutter.rubygem.version" => @version.number, "gemcutter.rubygem.platform" => @version.platform
    log_pushing

    true
  end

  # Overridden so we don't get megabytes of the raw data printing out
  def inspect
    attrs = { :@rubygem => @rubygem, :@owner => owner, :@message => @message, :@code => @code }.map do |attr, value|
      "#{attr}=#{value.inspect}"
    end
    "<Pusher #{attrs.join(' ')}>"
  end

  def verify_sigstore
    return true if attestations.blank?
    return notify("Pushing with an attestation requires trusted publishing", 400) unless api_key.trusted_publisher?

    policy = api_key.owner.to_sigstore_identity_policy

    artifact = Sigstore::Verification::V1::Artifact.new
    artifact.artifact = body.string

    attestations.each do |attestation|
      bundle = Sigstore::Bundle::V1::Bundle.decode_json_hash(attestation, registry: Sigstore::REGISTRY)

      verification_input = Sigstore::Verification::V1::Input.new
      verification_input.artifact = artifact
      verification_input.bundle = bundle
      input = Sigstore::VerificationInput.new(verification_input)
      sigstore_verification = sigstore_verifier.verify(input:, policy:, offline: true)
      logger.info do
        { message: "verifying sigstore bundles", sigstore_verification: sigstore_verification, policy: policy }
      end

      return notify("Attestation verification failed:\n#{sigstore_verification.reason}", 422) unless sigstore_verification.verified?
      return notify("Must provide at least v0.3 bundles", 422) unless input.sbundle.bundle_type >= Sigstore::BundleType::BUNDLE_0_3

      @version.attestations << Attestation.new(body: bundle, media_type: bundle.media_type)
    end

    StatsD.increment("attestation.verified", tags: { rubygem: rubygem.name })
    true
  rescue Sigstore::Error => e
    notify <<~MSG, 422
      Error verifying sigstore attestation:
      #{e.message}
    MSG
  end

  private

  def uploaded_spec_matches_version?
    return version.full_name == spec.original_name && version.gem_full_name == spec.full_name unless version.content_addressable?

    version.platform == spec.original_platform.to_s && version.gem_platform == spec.platform.to_s
  end

  def destroy_failed_push
    version = @version
    return unless version

    unless version.staged?
      version.destroy
      return
    end

    version.rubygem.transaction do
      version.rubygem.lock_version_writes!
      version.reload
      if version.staged?
        RubygemFs.instance.remove(
          version.staged_gem_storage_key,
          version.staged_spec_storage_key,
          version.gem_storage_key,
          version.spec_storage_key
        )
        version.destroy!
      end
    end
  rescue RubygemFs::S3::DeleteError, ActiveRecord::RecordNotFound
    nil
  end

  def after_write
    RackAttackReset.gem_push_backoff(@request.remote_ip, owner.to_gid) if @request&.remote_ip.present?
    if version.staged?
      StatsD.increment "push.success"
      return
    end

    GemCachePurger.call(rubygem.name)
    trace("gemcutter.pusher.after_version_write") do
      AfterVersionWriteJob.new(version:).perform(version:)
    end
    StatsD.increment "push.success"
    Rstuf::AddJob.perform_later(version:)
  end

  def notify(message, code) # rubocop:disable Naming/PredicateMethod
    logger.info { { message:, code:, owner: owner.to_gid, api_key: api_key&.id, rubygem: rubygem&.name, version: version&.full_name } }

    @message = message
    @code    = code
    false
  end

  # One transaction: a rejected or failed push must not commit partial state.
  def update
    rubygem.transaction do
      rubygem.lock_version_writes!
      # Pushes are serialized from here; re-read the claim and re-check authorization.
      remove_instance_variable(:@pending_trusted_publisher) if defined?(@pending_trusted_publisher)
      raise ActiveRecord::Rollback unless authorize

      refresh_staged_publishing_flag
      assign_new_version_status(version) if version

      rubygem.disown if reset_ownership?
      persist_version

      raise ActiveRecord::Rollback if rubygem.unowned? && !reestablish_ownership

      true
    end
  rescue ActiveRecord::RecordInvalid, ActiveRecord::Rollback, ActiveRecord::RecordNotUnique => e
    logger.info { { message: "Error updating rubygem", exception: e } }
    false
  end

  # Only disown an all-yanked gem when the pusher is not an owner and ownership is
  # re-established in this push; a claim only reclaims a released (pushable) name.
  def reset_ownership?
    rubygem.versions.indexed.none? && !owner.owns_gem?(rubygem) && (api_key.user? || (rubygem.pushable? && pending_trusted_publisher))
  end

  def missing_pending_owner?
    rubygem.pushable? && api_key.trusted_publisher? && pending_owner.nil?
  end

  # Rejections are reachable only for gems already ownerless: authorize requires ownership or a claim for pushable gems.
  def reestablish_ownership
    claimed_organization.add_new_rubygem!(rubygem, actor: rubygem.claimed_by) if rubygem.claimed_by

    if api_key.user?
      rubygem.create_ownership(owner)
    elsif pending_trusted_publisher
      logger.info { "Reifying pending publisher" }
      rubygem.create_ownership(pending_trusted_publisher.user)
      # Reuse an existing binding (an ownerless gem may still be bound); the claim's publisher
      # is never a record someone else created for the same repository.
      pending_trusted_publisher.trusted_publisher.rubygem_trusted_publishers.find_or_create_by!(rubygem: rubygem)
    elsif !api_key.trusted_publisher?
      return notify_unauthorized
    elsif pending_owner.nil?
      return notify_missing_pending_owner
    else
      return notify("No pending publisher found", 404)
    end

    true
  end

  def persist_version
    retries = 0
    begin
      rubygem.transaction(requires_new: true) do
        rubygem.update_attributes_from_gem_specification!(version, spec)
      end
    rescue ActiveRecord::RecordNotUnique => e
      raise e unless e.message.include?("index_versions_number_content_address")

      if retries >= 3
        StatsD.increment("push.content_address_collision_exhausted", tags: { rubygem: rubygem.name })
        notify("There was a problem saving your gem: could not generate a unique content address after multiple attempts. Please try again.", 409)
        raise e
      end

      StatsD.increment("push.content_address_collision", tags: { rubygem: rubygem.name })
      version.content_address = nil
      retries += 1
      retry
    end
  end

  def republish_notification(existing, incoming)
    if existing.indexed?
      notify("Repushing of gem versions is not allowed.\n" \
             "Please bump the version number and push a new different release.\n" \
             "See also `gem yank` if you want to unpublish the bad release.", 409)
    elsif existing.staged?
      notify_staged_republish(existing, incoming)
    elsif existing.deletion.nil?
      notify("It appears that #{existing.full_name} did not finish pushing.\n" \
             "Please contact support@rubygems.org for assistance if you pushed this gem more than a minute ago.", 409)
    else
      different_owner = "pushed by a previous owner of this gem " unless owner.owns_gem?(existing.rubygem)
      notify("A yanked version #{different_owner}already exists (#{existing.full_name}).\n" \
             "Repushing of gem versions is not allowed. Please use a new version and retry", 409)
    end
  end

  def notify_staged_republish(existing, incoming)
    if existing.sha256 == incoming.sha256 && existing.spec_sha256 == incoming.spec_sha256
      return notify("There was a problem saving your gem. Please try again.", 500) unless restore_staged_bytes(existing)

      notify("The staged version #{existing.to_title} already has these bytes.", 200)
    else
      notify("A staged version of #{existing.full_name} is waiting for approval. " \
             "Pushing different bytes for this version is not allowed.", 409)
    end
  end

  def restore_staged_bytes(existing)
    restored = existing.rubygem.transaction do
      existing.rubygem.lock_version_writes!
      existing.reload
      rewrite_staged_bytes(existing) if existing.staged?
    end
    restored
  rescue StandardError => e
    Rails.error.report(e, handled: true)
    false
  end

  def rewrite_staged_bytes(existing)
    gem_body = RubygemFs.instance.get(existing.staged_gem_storage_key)
    spec_body = RubygemFs.instance.get(existing.staged_spec_storage_key)
    unless staged_bytes_match?(gem_body, existing.sha256) && staged_bytes_match?(spec_body, existing.spec_sha256)
      RubygemFs.instance.store(existing.staged_gem_storage_key, body.string, public_acl: false,
                               checksum_sha256: existing.sha256, metadata: existing.gem_object_metadata)
      RubygemFs.instance.store(existing.staged_spec_storage_key, spec_contents, public_acl: false,
                               checksum_sha256: existing.spec_sha256)
    end
    true
  end

  def staged_bytes_match?(bytes, checksum)
    bytes.present? && Digest::SHA2.base64digest(bytes) == checksum
  end

  def notify_reserved
    notify("This gem name is reserved. You are not allowed to push this gem.", 403)
  end

  def notify_missing_pending_owner
    notify("Trusted publishing can only create a new gem when the workflow declares which RubyGems.org account will own it. " \
           "Pass that account's ID (shown on its Pending Trusted Publishers page) as the `owner` parameter when exchanging the " \
           "OIDC token for an API key - with rubygems/configure-rubygems-credentials or rubygems/release-gem, use a release that " \
           "supports the `owner` input - and make sure the account has an unexpired pending trusted publisher for #{rubygem.name}.", 403)
  end

  def notify_unauthorized
    if !api_key.user?
      notify("You are not allowed to push this gem.", 403)
    elsif rubygem.unconfirmed_ownership?(owner)
      notify("You do not have permission to push to this gem. " \
             "Please click the confirmation link we emailed you at #{owner.email} to verify ownership before pushing.", 403)
    else
      notify("You do not have permission to push to this gem. Ask an owner to add you with: gem owner #{rubygem.name} --add #{owner.email}", 403)
    end
  end

  def notify_invalid_gemspec(exception)
    if exception.cause.is_a?(YAMLSchema::Validator::UnexpectedAlias)
      notify_yaml_alias_error
    else
      notify_gem_processing_error(exception)
    end
  end

  def notify_yaml_alias_error
    notify <<~MSG, 422
      RubyGems.org cannot process this gem.
      Pushing gems where there are aliases in the YAML gemspec is no longer supported.
      Ensure you are using a recent version of RubyGems to build the gem by running
      `gem update --system` and then try pushing again.
    MSG
  end

  def notify_gem_processing_error(exception = nil)
    error_detail = extract_error_message(exception) if exception

    notify <<~MSG, 422
      RubyGems.org cannot process this gem.
      Please try rebuilding it and installing it locally to make sure it's valid.#{"\nError:\n#{error_detail}" if error_detail}
    MSG
  end

  def extract_error_message(exception)
    source = exception.cause || exception
    source.message.truncate(500)
  end

  def gem_security_policy
    @gem_security_policy ||= begin
      # Verify that the gem signatures match the certificate chain (if present)
      policy = PushPolicy.dup
      # Silence warnings from the verification
      stream = StringIO.new
      policy.ui = Gem::StreamUI.new(stream, stream, stream, false)
      policy
    end
  end

  def validate_signature_exists?
    return true if @spec.cert_chain.empty?

    signatures = @files.select { |file| file[/\.sig$/] }

    expected_signatures = %w[metadata.gz.sig data.tar.gz.sig checksums.yaml.gz.sig]
    expected_signatures.difference(signatures).empty?
  end

  def version_mfa_required?
    ActiveRecord::Type::Boolean.new.cast(spec.metadata["rubygems_mfa_required"])
  end

  # we validate that the version full_name == spec.original_name
  def write_gem(body, spec_contents)
    gem_contents = body.string
    metadata = version.gem_object_metadata

    if version.staged?
      RubygemFs.instance.store(version.staged_gem_storage_key, gem_contents, public_acl: false, checksum_sha256: version.sha256, metadata:)
      RubygemFs.instance.store(version.staged_spec_storage_key, spec_contents, public_acl: false, checksum_sha256: version.spec_sha256)
    else
      RubygemFs.instance.store(version.gem_storage_key, gem_contents, checksum_sha256: version.sha256, metadata:)
      RubygemFs.instance.store(version.spec_storage_key, spec_contents, checksum_sha256: version.spec_sha256)

      Fastly.purge(path: version.gem_storage_key)
      Fastly.purge(path: version.spec_storage_key)
    end
  end

  def assign_new_version_status(version)
    return unless version.new_record?

    version.status = stage_release? ? Version::STAGED : Version::PUSHING
  end

  def stage_release?
    rubygem.staged_publishing? && FeatureFlag.enabled?(FeatureFlag::STAGED_PUBLISHING)
  end

  def refresh_staged_publishing_flag
    return if rubygem.new_record?

    rubygem.staged_publishing = Rubygem.where(id: rubygem.id).pick(:staged_publishing)
  end

  def log_pushing
    logger.info do
      # this is needed because the version can be invalid!
      version =
        begin
          @version.as_json
        rescue StandardError
          {
            number: @version.number,
            platform: @version.platform
          }
        end

      { message: "Pushing gem", version:, rubygem: @version.rubygem.name, pusher: owner.as_json }
    end
  end

  def validate_spec
    spec.send(:invalidate_memoized_attributes) if spec.respond_to?(:invalidate_memoized_attributes, true)

    spec = self.spec.dup

    cert_chain = spec.cert_chain

    spec.abbreviate
    spec.sanitize

    # make sure we validate the cert chain, which gets snipped in abbreviate
    spec.cert_chain = cert_chain

    # Silence warnings from the verification
    stream = StringIO.new
    policy = SpecificationPolicy.new(spec)
    policy.ui = Gem::StreamUI.new(stream, stream, stream, false)
    policy.validate(false)
  end

  def serialize_spec # rubocop:disable Naming/PredicateMethod
    spec = self.spec.dup
    spec.abbreviate
    spec.sanitize
    @spec_contents = Gem.deflate(Marshal.dump(spec))
    true
  end

  # The trusted publisher record is shared by everyone naming the same repository and
  # workflow, so only a claim registered by the workflow-asserted owner counts; otherwise
  # anyone could pre-register a gem name and be granted ownership on its first push.
  # The claim may also live on the environment-less publisher (see
  # OIDC::TrustedPublisher::GitHubAction#authorizing_publishers); the key's own wins.
  def find_pending_trusted_publisher
    return unless api_key.trusted_publisher? && pending_owner

    publishers = owner.authorizing_publishers
    name = rubygem.name.strip
    claims = OIDC::PendingTrustedPublisher.unexpired
      .where(user: pending_owner, trusted_publisher: publishers)
      .where("UPPER(rubygem_name) = UPPER(?)", name).to_a

    publishers.filter_map do |publisher|
      matches = claims.select do |claim|
        claim.trusted_publisher_id == publisher.id && claim.trusted_publisher_type == publisher.class.polymorphic_name
      end
      matches.find { |claim| claim.rubygem_name == name } || matches.first
    end.first
  end

  def pending_trusted_publisher
    @pending_trusted_publisher = find_pending_trusted_publisher unless defined?(@pending_trusted_publisher)
    @pending_trusted_publisher
  end

  # The account asserted by the workflow at token exchange (see OIDC::TrustedPublisher::IdToken)
  def pending_owner
    return @pending_owner if defined?(@pending_owner)

    @pending_owner = api_key.trusted_publisher? ? api_key.oidc_trusted_publisher_id_token&.asserted_owner : nil
  end

  def organization_handle_from_spec
    spec.metadata["rubygems_organization"]
  end

  def authorize_organization_new_gem_claim
    return notify("Could not find organization '#{organization_handle_from_spec}'.", 404) unless claimed_organization

    actor = api_key.user? ? owner : pending_trusted_publisher&.user
    return rubygem.claim_for_organization(claimed_organization, by: actor) if actor && OrganizationPolicy.new(actor, claimed_organization).add_gem?

    notify("You do not have permission to add a gem to organization '#{claimed_organization.handle}'.", 403)
  end

  def claimed_organization
    @claimed_organization ||= Organization.find_by_handle(organization_handle_from_spec)
  end

  def sigstore_verifier
    @sigstore_verifier ||= Sigstore::Verifier.production
  end
end
