# frozen_string_literal: true

class StagedPublish::Publish < StagedPublish::Base
  def call
    staged_bytes = read_staged_bytes
    return false unless staged_bytes

    return false unless start_publish(staged_bytes)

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

  private

  def read_staged_bytes
    gem_bytes = RubygemFs.instance.get(version.staged_gem_storage_key)
    spec_bytes = RubygemFs.instance.get(version.staged_spec_storage_key)
    return notify(I18n.t("staged_versions.mismatch"), 422) unless staged_bytes_match?(gem_bytes, spec_bytes)

    [gem_bytes, spec_bytes]
  rescue StandardError => e
    fail_publish(e)
  end

  def start_publish(staged_bytes)
    gem_bytes, spec_bytes = staged_bytes
    rubygem.transaction do
      rubygem.lock_version_writes!
      version.reload
      publish_upload(gem_bytes, spec_bytes)
    end
  rescue StandardError => e
    fail_publish(e)
  end

  def publish_upload(gem_bytes, spec_bytes)
    return notify(I18n.t("staged_versions.not_staged"), 404) unless version.staged?
    return notify(I18n.t("staged_versions.mismatch"), 422) unless staged_bytes_match?(gem_bytes, spec_bytes)

    version.update!(status: Version::PUSHING)
    true
  end

  def staged_bytes_match?(gem_bytes, spec_bytes)
    bytes_match?(gem_bytes, version.sha256) && bytes_match?(spec_bytes, version.spec_sha256)
  end

  def write_public_bytes(gem_bytes, spec_bytes)
    RubygemFs.instance.store(version.gem_storage_key, gem_bytes, checksum_sha256: version.sha256, metadata: version.gem_object_metadata)
    RubygemFs.instance.store(version.spec_storage_key, spec_bytes, checksum_sha256: version.spec_sha256)

    true
  rescue StandardError => e
    revert_failed_public_write
    fail_publish(e)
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

  def announce
    FastlyPurgeJob.perform_later(path: version.gem_storage_key, soft: false)
    FastlyPurgeJob.perform_later(path: version.spec_storage_key, soft: false)
    GemCachePurger.call(rubygem.name)
    Rstuf::AddJob.perform_later(version:)
  rescue StandardError => e
    Rails.error.report(e, handled: true)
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
end
