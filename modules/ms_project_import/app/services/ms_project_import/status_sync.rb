module MsProjectImport
  # Sets the status of existing work packages from their % complete (see WorkPackages::StatusFromProgress): used once
  # for the data that exists already, and after an MS Project import (the rolled-up % of the summary tasks is written
  # straight to the table, so the model rule does not see it). Not part of the daily rebuild: a status somebody set by
  # hand must stay until the % changes again.
  class StatusSync
    SKIP_TYPES = %w[Risk Issue Action Decision].freeze
    KEEP_STATUSES = ["On hold", "Rejected"].freeze

    # project_ids: all work packages of those projects; work_package_ids: just those (a re-import touches only the tasks
    # it changed and the summary tasks above them)
    def self.call(project_ids: nil, work_package_ids: nil)
      c = ActiveRecord::Base.connection
      ids = ["New", "In progress", "Completed"].map { |n| c.select_value("SELECT id FROM statuses WHERE name = #{c.quote(n)}") }
      return 0 if ids.any?(&:nil?)

      new_id, progress_id, closed_id = ids
      keep = KEEP_STATUSES.map { |n| c.quote(n) }.join(",")
      skip = SKIP_TYPES.map { |n| c.quote(n) }.join(",")
      scope = +""
      scope << " AND w.project_id IN (#{Array(project_ids).map(&:to_i).join(',')})" if project_ids
      scope << " AND w.id IN (#{Array(work_package_ids).map(&:to_i).join(',')})" if work_package_ids
      target = "CASE WHEN COALESCE(w.derived_done_ratio, w.done_ratio, 0) >= 100 THEN #{closed_id} " \
               "WHEN COALESCE(w.derived_done_ratio, w.done_ratio, 0) > 0 THEN #{progress_id} ELSE #{new_id} END"
      c.update(<<~SQL.squish)
        UPDATE work_packages w SET status_id = #{target}, updated_at = now()
        FROM types ty, statuses st
        WHERE ty.id = w.type_id AND st.id = w.status_id AND ty.name NOT IN (#{skip}) AND st.name NOT IN (#{keep})
          AND w.status_id <> (#{target}) #{scope}
      SQL
    end
  end
end
