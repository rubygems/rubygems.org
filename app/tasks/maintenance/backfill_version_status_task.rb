# frozen_string_literal: true

class Maintenance::BackfillVersionStatusTask < MaintenanceTasks::Task
  def collection
    Version.where(status: nil)
  end

  def process(version)
    Version.transaction do
      locked = Version.lock.find_by(id: version.id)
      next if locked.nil? || locked.status.present?

      locked.update_column(:status, status_for(locked))
    end
  end

  private

  def status_for(version)
    return Version::PUBLISHED if version.indexed?
    return Version::YANKED if version.yanked_at.present? || matching_deletion?(version)

    Version::PUSHING
  end

  def matching_deletion?(version)
    return true if version.deletion.present?

    Deletion.where(version_id: nil, rubygem: version.rubygem.name, number: version.number, platform: version.platform)
      .where("ruby_abi IS NULL OR ruby_abi = ?", version.ruby_abi)
      .exists?
  end
end
