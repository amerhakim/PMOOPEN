class RebuildMsProjectStyleProgress < ActiveRecord::Migration[8.1]
  # % complete like MS Project for every project that already exists: tasks with no progress count as 0 % with their
  # full weight, and a summary task has no work of its own (see MsProjectImport::ProgressRebuild).
  def up
    return unless defined?(MsProjectImport::ProgressRebuild)

    result = MsProjectImport::ProgressRebuild.call
    say "progress rebuilt: #{result.inspect}"
  end

  def down; end
end
