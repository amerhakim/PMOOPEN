class OpenStatusWorkflowsAndSyncStatusesToProgress < ActiveRecord::Migration[8.1]
  # 1. Every status can be chosen for every work package type by the PMO roles (Project Manager, Program Manager,
  #    Portfolio Manager, PMO Director, ...). Until now only Member, Project admin and Work package editor had
  #    transitions, so a Project Manager could only ever see "New". Member and Project admin also get the RAID types
  #    (Risk, Issue, Action, Decision), which had no workflow at all.
  # 2. The status of the existing work packages follows their % complete (New / In progress / Completed). The finished status, "Closed", is renamed "Completed".
  RAID = %w[Risk Issue Action Decision].freeze

  def up
    execute("UPDATE statuses SET name = 'Completed' WHERE name = 'Closed' AND NOT EXISTS (SELECT 1 FROM statuses WHERE name = 'Completed')")
    add_transitions(manager_role_ids, select_values("SELECT id FROM types"))
    add_transitions(select_values("SELECT id FROM roles WHERE type = 'ProjectRole' AND name IN ('Member', 'Project admin')"),
                    select_values("SELECT id FROM types WHERE name IN (#{RAID.map { |n| quote(n) }.join(',')})"))
    synced = MsProjectImport::StatusSync.call
    say "statuses set from % complete: #{synced} work packages"
  end

  def down; end

  private

  def manager_role_ids
    select_values("SELECT id FROM roles WHERE type = 'ProjectRole' AND builtin = 0 AND name NOT IN ('Member', 'Project admin', 'Reader')")
  end

  def add_transitions(role_ids, type_ids)
    return if role_ids.empty? || type_ids.empty?

    execute(<<~SQL.squish)
      INSERT INTO workflows (type_id, role_id, old_status_id, new_status_id, author, assignee)
      SELECT t.id, r.id, o.id, n.id, false, false
      FROM types t, roles r, statuses o, statuses n
      WHERE t.id IN (#{type_ids.join(',')}) AND r.id IN (#{role_ids.join(',')})
        AND NOT EXISTS (SELECT 1 FROM workflows w WHERE w.type_id = t.id AND w.role_id = r.id AND w.old_status_id = o.id
                        AND w.new_status_id = n.id AND w.author = false AND w.assignee = false)
    SQL
  end
end
