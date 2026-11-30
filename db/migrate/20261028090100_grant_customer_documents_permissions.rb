class GrantCustomerDocumentsPermissions < ActiveRecord::Migration[8.1]
  # Project and Program Managers upload (and remove) the contract, LPO and proposal files of their projects, and
  # see them together with the PMO Director. Nobody else gets either permission.
  MANAGE = %w[manage_customer_documents].freeze
  VIEW = %w[view_customer_documents].freeze
  MANAGERS = ["Project Manager", "Program Manager"].freeze
  VIEWERS = (MANAGERS + ["PMO Director"]).freeze

  def up
    ProjectRole.find_each do |role|
      add = []
      add += VIEW if VIEWERS.include?(role.name)
      add += MANAGE if MANAGERS.include?(role.name)
      next if add.empty?

      role.permissions = (role.permissions + add).uniq
      role.save!
    end
  end

  def down
    ProjectRole.find_each do |role|
      next if (role.permissions.map(&:to_s) & (VIEW + MANAGE)).empty?

      role.permissions -= (VIEW + MANAGE).map(&:to_sym)
      role.save!
    end
  end
end
