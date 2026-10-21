module MsProjectImport
  # % Complete the way MS Project does it. Every task weighs its duration (work = duration x 8 h) and a summary
  # task is the weighted average of ALL the tasks under it: a task with no progress counts as 0 % with its full
  # weight (so a project with 3 of 100 days done shows 3 %, not the average of the few tasks that have a %).
  #
  #   task with no children:  remaining work = work x (1 - % complete); no % counts as 0 %
  #   summary task:           no work of its own; total work, total remaining work and total % = sums over the tasks
  #                           WITHOUT children below it
  #
  # WorkPackages::UpdateAncestorsService keeps these sums for every later edit (once a summary task has no work of its
  # own, "own + below" is just "below"); this rebuilds the figures of existing tasks (after an import, and once for
  # the data that was imported before).
  class ProgressRebuild
    def self.call(project_ids: nil, dry_run: false)
      new(project_ids:).call(dry_run:)
    end

    def initialize(project_ids: nil)
      @project_ids = Array(project_ids).presence
    end

    # => { summary_work_cleared: n, remaining_filled: n, parents_recomputed: n } (rows changed; their updated_at moves on,
    # so the cached API representation of a changed task is not served any more)
    def call(dry_run: false)
      result = {}
      ActiveRecord::Base.transaction do
        result[:summary_work_cleared] = clear_summary_task_work
        result[:remaining_filled] = fill_remaining_work
        result[:parents_recomputed] = recompute_summary_tasks
        raise ActiveRecord::Rollback if dry_run
      end
      result
    end

    private

    def connection = ActiveRecord::Base.connection

    def scope_sql(column)
      @project_ids ? "AND #{column}.project_id IN (#{@project_ids.map(&:to_i).join(',')})" : ""
    end

    def clear_summary_task_work
      connection.update(<<~SQL.squish)
        UPDATE work_packages w
        SET estimated_hours = NULL, remaining_hours = NULL, updated_at = now()
        WHERE (w.estimated_hours IS NOT NULL OR w.remaining_hours IS NOT NULL)
          AND w.duration IS NOT NULL
          AND EXISTS (SELECT 1 FROM work_packages ch WHERE ch.parent_id = w.id) #{scope_sql('w')}
      SQL
    end

    def fill_remaining_work
      connection.update(<<~SQL.squish)
        UPDATE work_packages w
        SET remaining_hours = round((w.estimated_hours * (1 - COALESCE(w.done_ratio, 0) / 100.0))::numeric, 2), updated_at = now()
        WHERE w.estimated_hours IS NOT NULL AND w.remaining_hours IS NULL #{scope_sql('w')}
      SQL
    end

    def recompute_summary_tasks
      excluded = connection.column_exists?(:statuses, :excluded_from_totals) ? "AND NOT st.excluded_from_totals" : ""
      connection.update(<<~SQL.squish)
        UPDATE work_packages a
        SET derived_estimated_hours = s.work,
            derived_remaining_hours = s.remaining,
            derived_done_ratio = CASE WHEN s.work > 0 THEN round(((s.work - s.remaining) / s.work * 100)::numeric)::int END,
            updated_at = now()
        FROM (
          SELECT h.ancestor_id,
                 sum(d.estimated_hours) AS work,
                 sum(COALESCE(d.remaining_hours, d.estimated_hours * (1 - COALESCE(d.done_ratio, 0) / 100.0))) AS remaining
          FROM work_package_hierarchies h
          JOIN work_packages d ON d.id = h.descendant_id
          JOIN statuses st ON st.id = d.status_id
          WHERE h.generations > 0 AND d.estimated_hours IS NOT NULL #{excluded}
            AND NOT EXISTS (SELECT 1 FROM work_packages ch WHERE ch.parent_id = d.id)
          GROUP BY h.ancestor_id
        ) s
        WHERE a.id = s.ancestor_id #{scope_sql('a')}
          AND (a.derived_estimated_hours IS DISTINCT FROM s.work OR a.derived_remaining_hours IS DISTINCT FROM s.remaining
               OR a.derived_done_ratio IS DISTINCT FROM CASE WHEN s.work > 0 THEN round(((s.work - s.remaining) / s.work * 100)::numeric)::int END)
      SQL
    end
  end
end
