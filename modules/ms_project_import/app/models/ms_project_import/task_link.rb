module MsProjectImport
  # Task `unique_id` of the file `source_filename` <-> the work package it became in `project`.
  class TaskLink < ApplicationRecord
    self.table_name = "ms_project_import_task_links"

    belongs_to :project
    belongs_to :work_package
  end
end
