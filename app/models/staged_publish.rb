# frozen_string_literal: true

class StagedPublish
  attr_reader :version, :message, :code

  def initialize(version)
    @version = version
  end

  def gem_body
    body = RubygemFs.instance.get(version.staged_gem_storage_key)
    notify(I18n.t("staged_versions.missing"), 404) unless body
    body
  end

  def publish
    published = begin
      rubygem.transaction do
        rubygem.lock_version_writes!
        version.reload
        publish_upload
      end
    rescue StandardError => e
      Rails.error.report(e, handled: true)
      cleanup_failed_publish
      notify(I18n.t("staged_versions.failed"), 500)
    end
    announce if published
    published
  end

  def discard(action = nil)
    discarded = rubygem.transaction do
      rubygem.lock_version_writes!
      version.reload
      discard_upload
    end

    if discarded
      notify(I18n.t("staged_versions.discarded", version: version.to_title, action:), 200) if action
      true
    else
      notify(I18n.t("staged_versions.not_staged"), 404)
    end
  end

  def remove_public_keys
    remove_public_keys_if_still_staged
  end

  private

  delegate :rubygem, to: :version

  def publish_upload
    return notify(I18n.t("staged_versions.not_staged"), 404) unless version.staged?

    gem_bytes = RubygemFs.instance.get(version.staged_gem_storage_key)
    spec_bytes = RubygemFs.instance.get(version.staged_spec_storage_key)
    return notify(I18n.t("staged_versions.mismatch"), 422) unless staged_bytes_match?(gem_bytes, spec_bytes)

    store_public_bytes(gem_bytes, spec_bytes)
    AfterVersionWriteJob.new(version:).perform(version:)
    notify(I18n.t("staged_versions.published", version: version.to_title), 200)
    true
  end

  def staged_bytes_match?(gem_bytes, spec_bytes)
    bytes_match?(gem_bytes, version.sha256) && bytes_match?(spec_bytes, version.spec_sha256)
  end

  def store_public_bytes(gem_bytes, spec_bytes)
    RubygemFs.instance.store(version.gem_storage_key, gem_bytes, checksum_sha256: version.sha256, metadata: version.gem_object_metadata)
    RubygemFs.instance.store(version.spec_storage_key, spec_bytes, checksum_sha256: version.spec_sha256)
  end

  def discard_upload
    return unless version.staged?

    RubygemFs.instance.remove(
      version.staged_gem_storage_key,
      version.staged_spec_storage_key,
      version.gem_storage_key,
      version.spec_storage_key
    )
    version.destroy!
  end

  def announce
    Fastly.purge(path: version.gem_storage_key)
    Fastly.purge(path: version.spec_storage_key)
    GemCachePurger.call(rubygem.name)
    Rstuf::AddJob.perform_later(version:)
  end

  def cleanup_failed_publish
    remove_public_keys_if_still_staged
  rescue RubygemFs::S3::DeleteError => e
    Rails.error.report(e, handled: true)
    RemoveStagedPublicKeysJob.perform_later(version:)
  end

  def remove_public_keys_if_still_staged
    rubygem.transaction do
      rubygem.lock_version_writes!
      version.reload
      RubygemFs.instance.remove(version.gem_storage_key, version.spec_storage_key) if version.staged?
    end
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def bytes_match?(body, checksum)
    body.present? && Digest::SHA2.base64digest(body) == checksum
  end

  def notify(message, code) # rubocop:disable Naming/PredicateMethod
    @message = message
    @code    = code
    false
  end
end
