# frozen_string_literal: true

class Maintenance::BackfillRubygemVersionsCountTask < MaintenanceTasks::Task
  def collection
    Rubygem.all
  end

  def process(rubygem)
    Rubygem.transaction do
      rubygem.lock_version_writes!
      Rubygem.reset_counters(rubygem.id, :versions)
    end
  end
end
