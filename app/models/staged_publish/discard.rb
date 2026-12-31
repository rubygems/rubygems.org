# frozen_string_literal: true

class StagedPublish::Discard < StagedPublish::Base
  def call
    rubygem.transaction do
      rubygem.lock_version_writes!
      version.reload
      next notify(I18n.t("staged_versions.not_staged"), 404) unless version.staged?

      remove_staged_keys
      version.destroy!
      notify(I18n.t("staged_versions.discarded", version: version.to_title), 200)
      true
    end
  end

  private

  def remove_staged_keys
    RubygemFs.instance.remove(
      version.staged_gem_storage_key,
      version.staged_spec_storage_key,
      version.gem_storage_key,
      version.spec_storage_key
    )
  end
end
