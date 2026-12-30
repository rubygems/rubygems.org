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
    staged_bytes = start_publish
    return false unless staged_bytes

    gem_bytes, spec_bytes = staged_bytes
    return false unless write_public_bytes(gem_bytes, spec_bytes)

    begin
      AfterVersionWriteJob.new(version:).perform(version:)
    rescue StandardError => e
      return fail_publish(e)
    end

    notify(I18n.t("staged_versions.published", version: version.to_title), 200)
    delete_staged_keys
    announce
    true
  end

  def discard
    discarded = rubygem.transaction do
      rubygem.lock_version_writes!
      version.reload
      discard_upload
    end

    if discarded
      notify(I18n.t("staged_versions.discarded", version: version.to_title), 200)
      true
    else
      notify(I18n.t("staged_versions.not_staged"), 404)
    end
  end

  private

  delegate :rubygem, to: :version

  def start_publish
    rubygem.transaction do
      rubygem.lock_version_writes!
      version.reload
      publish_upload
    end
  rescue StandardError => e
    fail_publish(e)
  end

  def publish_upload
    return notify(I18n.t("staged_versions.not_staged"), 404) unless version.staged?

    gem_bytes = RubygemFs.instance.get(version.staged_gem_storage_key)
    spec_bytes = RubygemFs.instance.get(version.staged_spec_storage_key)
    return notify(I18n.t("staged_versions.mismatch"), 422) unless staged_bytes_match?(gem_bytes, spec_bytes)

    version.update!(status: Version::PUSHING)
    [gem_bytes, spec_bytes]
  end

  def staged_bytes_match?(gem_bytes, spec_bytes)
    bytes_match?(gem_bytes, version.sha256) && bytes_match?(spec_bytes, version.spec_sha256)
  end

  def write_public_bytes(gem_bytes, spec_bytes)
    store_public_bytes(gem_bytes, spec_bytes)
    true
  rescue StandardError => e
    revert_failed_public_write
    fail_publish(e)
  end

  def store_public_bytes(gem_bytes, spec_bytes)
    RubygemFs.instance.store(version.gem_storage_key, gem_bytes, checksum_sha256: version.sha256, metadata: version.gem_object_metadata)
    RubygemFs.instance.store(version.spec_storage_key, spec_bytes, checksum_sha256: version.spec_sha256)
  end

  def revert_failed_public_write
    rubygem.transaction do
      rubygem.lock_version_writes!
      version.reload
      restore_staged
    end
  rescue RubygemFs::S3::DeleteError => e
    Rails.error.report(e, handled: true)
  end

  def restore_staged
    return unless version.status == Version::PUSHING

    RubygemFs.instance.remove(version.gem_storage_key, version.spec_storage_key)
    version.update!(status: Version::STAGED)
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

  def delete_staged_keys
    RubygemFs.instance.remove(version.staged_gem_storage_key, version.staged_spec_storage_key)
  rescue RubygemFs::S3::DeleteError
    nil
  end

  def bytes_match?(body, checksum)
    body.present? && Digest::SHA2.base64digest(body) == checksum
  end

  def fail_publish(error)
    Rails.error.report(error, handled: true)
    notify(I18n.t("staged_versions.failed"), 500)
  end

  def notify(message, code) # rubocop:disable Naming/PredicateMethod
    @message = message
    @code    = code
    false
  end
end
