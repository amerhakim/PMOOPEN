class PoInvoiceFilesController < ApplicationController
  before_action :find_project
  before_action :authorize
  before_action :find_file, only: %i[download destroy attach]

  def create
    po = VendorManagement::PurchaseOrder.where(project: @project).find(params[:purchase_order_id])
    payment = params[:po_payment_id].presence && po.po_payments.find(params[:po_payment_id])
    invoice = params[:po_invoice_id].presence && po.po_invoices.find(params[:po_invoice_id])
    files = Array(params[:files]).select { |f| f.respond_to?(:original_filename) }
    if files.empty?
      redirect_to back_path(po), alert: t("vendor_management.po_invoices.no_files")
      return
    end

    saved = 0
    errors = []
    files.each do |file|
      record = VendorManagement::PoInvoiceFile.from_upload(file, purchase_order: po, payment:, invoice:, user: User.current)
      if record.save
        saved += 1
      else
        errors << "#{file.original_filename}: #{record.errors.full_messages.to_sentence}"
      end
    end

    flash[:notice] = t("vendor_management.po_invoices.uploaded", count: saved) if saved.positive?
    flash[:error] = errors.join(" | ") if errors.any?
    redirect_to back_path(po)
  end

  def download
    send_data @file.data, filename: @file.filename, type: @file.content_type.presence || "application/octet-stream",
                          disposition: "attachment"
  end

  # Moves a file that belongs to no invoice yet to one of the PO's invoices
  def attach
    invoice = @file.purchase_order.po_invoices.find(params[:po_invoice_id])
    VendorManagement::PoInvoiceFile.where(id: @file.id).update_all(po_invoice_id: invoice.id)
    redirect_to back_path(@file.purchase_order),
                notice: t("vendor_management.po_invoices.file_attached", number: invoice.invoice_no)
  end

  def destroy
    po = @file.purchase_order
    @file.destroy
    redirect_to back_path(po), notice: t("vendor_management.po_invoices.deleted")
  end

  private

  def find_project
    @project = Project.find(params[:project_id])
  end

  def find_file
    @file = VendorManagement::PoInvoiceFile.where(project: @project).find(params[:id])
  end

  # Uploads and deletes started on the Vendor invoices page return there; the PO page returns to itself.
  def back_path(po)
    return projects_vendor_management_vendor_invoices_path(@project) if params[:return_to] == "invoices"

    projects_edit_vendor_management_purchase_order_path(@project, po, anchor: "po-invoices")
  end
end
