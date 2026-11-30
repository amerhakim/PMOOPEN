class CreateProjectDates < ActiveRecord::Migration[8.1]
  # When a project starts and when it ends. Each end is a date picked by hand, or the date of one of the project's
  # milestones (then the date follows the milestone). Kept apart from the project itself, so nothing of the core changes.
  def change
    create_table :project_dates do |t|
      t.references :project, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.date :start_date
      t.date :end_date
      t.references :start_milestone, foreign_key: { to_table: :work_packages, on_delete: :nullify }
      t.references :end_milestone, foreign_key: { to_table: :work_packages, on_delete: :nullify }
      t.timestamps
    end
  end
end
