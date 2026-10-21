module MsProjectImport
  # Daily: rebuilds the % complete figures of every project (see MsProjectImport::ProgressRebuild), so that they are
  # right whatever way the tasks were created or changed (imports, API, scripts).
  class ProgressRebuildJob < ApplicationJob
    queue_with_priority :low

    def perform
      MsProjectImport::ProgressRebuild.call
    end
  end
end
