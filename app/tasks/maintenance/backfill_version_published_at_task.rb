# frozen_string_literal: true

class Maintenance::BackfillVersionPublishedAtTask < MaintenanceTasks::Task
  def collection
    Version.indexed.where(published_at: nil)
  end

  def process(version)
    version.transaction do
      version.reload
      return if version.published_at.present? || !version.indexed?

      version.update_column(:published_at, version.created_at)
    end
  end
end
