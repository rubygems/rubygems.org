# frozen_string_literal: true

class Maintenance::BackfillVersionPublishedAtTask < MaintenanceTasks::Task
  def collection
    Version.indexed.where(published_at: nil)
  end

  def process(version)
    Version.where(id: version.id, published_at: nil, indexed: true)
      .update_all(Arel.sql("published_at = created_at"))
  end
end
