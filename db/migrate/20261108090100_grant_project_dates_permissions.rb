class GrantProjectDatesPermissions < ActiveRecord::Migration[8.1]
  # The project and program managers set the start and end of their projects; the PMO Director sees them (and may set
  # them too). Nobody else gets either permission.
  VIEW = %w[view_project_dates].freeze
  EDIT = %w[edit_project_dates].freeze
  ROLES = ["Project Manager", "Program Manager", "PMO Director"].freeze

  def up
    ProjectRole.where(name: ROLES).find_each do |role|
      role.permissions = (role.permissions + VIEW + EDIT).uniq
      role.save!
    end
  end

  def down
    ProjectRole.find_each do |role|
      next if (role.permissions.map(&:to_s) & (VIEW + EDIT)).empty?

      role.permissions -= (VIEW + EDIT).map(&:to_sym)
      role.save!
    end
  end
end
