module VendorManagement
  # The three states a project can be in for the Active / Completed / Archived pages of the purchase orders and the
  # vendor invoices. Nothing is copied or moved when a project changes state: the state is read from the project itself
  # (projects.active and projects.status_code) every time a page is built, so a project that is archived, completed or
  # brought back shows its purchase orders and invoices on the right page at once.
  module ProjectState
    STATES = %w[active completed archived].freeze

    # `projects` is a Project relation; returns it narrowed to the state (unchanged for nil)
    def self.scope(projects, state)
      finished = Project.status_codes["finished"]
      case state
      when "archived" then projects.where(active: false)
      when "completed" then projects.where(active: true, status_code: finished)
      when "active" then projects.where(active: true).where("projects.status_code IS NULL OR projects.status_code <> ?", finished)
      else projects
      end
    end
  end
end
