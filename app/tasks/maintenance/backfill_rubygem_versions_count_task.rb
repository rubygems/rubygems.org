# frozen_string_literal: true

class Maintenance::BackfillRubygemVersionsCountTask < MaintenanceTasks::Task
  def collection
    Rubygem.all
  end

  def process(rubygem)
    Rubygem.transaction do
      rubygem.lock_version_writes!
      count = Version.where(rubygem_id: rubygem.id).count
      Rubygem.where(id: rubygem.id).where.not(versions_count: count).update_all(versions_count: count)
    end
  end
end
