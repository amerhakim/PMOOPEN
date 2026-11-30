# The Gantt chart opens with the whole plan of the project. New projects get the module by default; this gives it to the
# projects made before, wherever work package tracking is on (the chart depends on it).
class EnableGanttInAllProjects < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      INSERT INTO enabled_modules (project_id, name)
      SELECT tracking.project_id, 'gantt'
      FROM enabled_modules tracking
      WHERE tracking.name = 'work_package_tracking'
        AND NOT EXISTS (
          SELECT 1 FROM enabled_modules gantt WHERE gantt.project_id = tracking.project_id AND gantt.name = 'gantt'
        )
    SQL
  end

  # Not undone: which projects had the module before is not recorded, and switching it off again could hide a chart
  # somebody was using.
  def down; end
end
