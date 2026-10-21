class VendorInvoicesController < ApplicationController
  before_action :find_project
  before_action :authorize

  menu_item :vendor_management_vendor_invoices

  def index
    @can_edit = User.current.allowed_in_project?(:edit_vendor_management, @project)
    @purchase_orders = VendorManagement::PurchaseOrder.without_blobs.where(project: @project).includes(:vendor,
                                                                                                       :po_payments).order(:po_number).to_a
    @overview = VendorManagement::VendorInvoiceOverview.new([@project.id]).call
  end

  private

  def find_project
    @project = Project.find(params[:project_id])
  end
end
