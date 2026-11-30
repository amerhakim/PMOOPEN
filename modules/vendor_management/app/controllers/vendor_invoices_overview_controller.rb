class VendorInvoicesOverviewController < ApplicationController
  # The same page across every project the user can see (under "Vendor and Procurement"). Uploading stays on a
  # project's own page; here files are browsed and downloaded. Which projects count follows the permission of
  # the project-scoped pages (VendorManagement::ViewableProjects).
  layout "global"

  before_action :require_login
  no_authorization_required! :index, :active, :completed, :archived

  menu_item :vendor_management_vendor_invoices_home
  menu_item :vendor_management_active_vendor_invoices_home, only: :active
  menu_item :vendor_management_completed_vendor_invoices_home, only: :completed
  menu_item :vendor_management_archived_vendor_invoices_home, only: :archived

  # The same page again for the vendor invoices of the projects that are running, completed (not archived yet) or archived.
  VendorManagement::ProjectState::STATES.each do |state|
    define_method(state) do
      @state = state
      index
      render :index
    end
  end

  def index
    # Built to stay fast with very many projects and purchase orders: the projects stay a sub-query in the SQL (no list
    # of ids), the permission to edit is asked once for the projects on the page, and the drop-downs only hold what is
    # on the page (the projects that have purchase orders, the purchase orders of the invoices listed).
    viewable = VendorManagement::ProjectState.scope(VendorManagement::ViewableProjects.for(User.current), @state)
    @projects = viewable.where(id: VendorManagement::PurchaseOrder.select(:project_id)).order(:name).to_a
    @project_filter = params.dig(:q, :project_id).presence
    in_scope = @project_filter ? viewable.where(id: @project_filter) : viewable
    @overview = VendorManagement::VendorInvoiceOverview.new(in_scope).call
    on_page = @overview.invoices.map { |invoice| invoice.purchase_order.project_id }.uniq
    @editable_ids = Project.allowed_to(User.current, :edit_vendor_management).where(id: on_page).pluck(:id)
    @filter_purchase_orders = @overview.invoices.map(&:purchase_order).uniq.sort_by(&:po_number)
  end
end
