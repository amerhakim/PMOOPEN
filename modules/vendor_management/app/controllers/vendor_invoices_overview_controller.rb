class VendorInvoicesOverviewController < ApplicationController
  # The same page across every project the user can see (under "Vendor and Procurement"). Uploading stays on a
  # project's own page; here files are browsed and downloaded. Which projects count follows the permission of
  # the project-scoped pages (VendorManagement::ViewableProjects).
  layout "global"

  before_action :require_login
  no_authorization_required! :index

  menu_item :vendor_management_vendor_invoices_home

  def index
    @projects = VendorManagement::ViewableProjects.for(User.current).order(:name).to_a
    @project_filter = params.dig(:q, :project_id).presence
    ids = @project_filter ? @projects.select { |p| p.id.to_s == @project_filter }.map(&:id) : @projects.map(&:id)
    @overview = VendorManagement::VendorInvoiceOverview.new(ids).call
    @editable_ids = @projects.select { |p| User.current.allowed_in_project?(:edit_vendor_management, p) }.map(&:id)
    @filter_purchase_orders = VendorManagement::PurchaseOrder.without_blobs.where(project_id: ids).includes(:vendor,
                                                                                                            :project).order(:po_number).to_a
  end
end
