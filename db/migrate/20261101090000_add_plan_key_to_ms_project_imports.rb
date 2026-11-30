class AddPlanKeyToMsProjectImports < ActiveRecord::Migration[8.1]
  # The name of the plan an import belongs to: the file name it was first imported under. A file uploaded again under
  # another name (a copy, "plan (1).mpp") that turns out to be a new version of that plan keeps its key, so it updates
  # the plan instead of starting a second one. Empty on older imports: their own file name is the key.
  def change
    add_column :ms_project_imports, :plan_key, :string
  end
end
