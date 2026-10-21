class CreateMsProjectImportTaskLinks < ActiveRecord::Migration[8.1]
  # Which work package is which task of an imported file (by the task's MS Project id), so importing the same file name
  # again can apply only what changed. sync_summary tells what a re-import did.
  def change
    create_table :ms_project_import_task_links do |t|
      t.references :project, null: false, foreign_key: { on_delete: :cascade }
      t.string :source_filename, null: false
      t.integer :unique_id, null: false
      t.references :work_package, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
    end
    add_index :ms_project_import_task_links, %i[project_id source_filename unique_id], unique: true,
                                                                                       name: "index_ms_import_task_links_on_file_and_task"

    add_column :ms_project_imports, :sync_summary, :text
  end
end
