module VendorManagement
  # The projects whose data a user may see for a module -- one definition for the Purchase Orders
  # overview, for the figures the Vendors list shows (PO count, total) and for the invoice figures on
  # the Purchase Orders cards, so that a number on one page always matches the list it links to.
  #
  # Archived projects are included: their purchase orders and invoices still exist. Admins see every
  # archived project; others only those where their role grants the permission.
  class ViewableProjects
    def self.for(user, permission: :view_vendor_management, module_name: "vendor_management")
      active = Project.allowed_to(user, permission)
      archived = Project.where(active: false)
                        .where(id: EnabledModule.where(name: module_name).select(:project_id))
      unless user.admin?
        roles = Role.joins(:role_permissions).where(role_permissions: { permission: permission.to_s }).select(:id)
        archived = archived.where(id: Member.joins(:member_roles)
                                            .where(user_id: user.id, member_roles: { role_id: roles }).select(:project_id))
      end
      Project.where(id: active.select(:id)).or(Project.where(id: archived.select(:id)))
    end
  end
end
