class PoInvoicesController < ApplicationController
  before_action :find_project
  before_action :authorize
  before_action :find_invoice, only: %i[edit update destroy]

  def edit; end

  def create
    po = VendorManagement::PurchaseOrder.without_blobs.where(project: @project).find(params[:purchase_order_id])
    invoice = po.po_invoices.new(invoice_params.merge(created_by: User.current))
    if invoice.save
      problems = save_files(invoice)
      flash[:notice] = t("vendor_management.po_invoices.invoice_added", number: invoice.invoice_no)
      flash[:error] = problems.join(" | ") if problems.any?
    else
      flash[:error] = invoice.errors.full_messages.to_sentence
    end
    redirect_to back_path(po)
  end

  READABLE = %w[.pdf .png .jpg .jpeg .tif .tiff .gif .webp].freeze
  MAX_READ = 15.megabytes

  # "Add with AI": reads the uploaded invoice and suggests the fields and the purchase order; saves nothing
  def read
    file = params[:file]
    return render_read_error(t("vendor_management.invoice_ai.unsupported")) unless file.respond_to?(:original_filename) && READABLE.include?(File.extname(file.original_filename).downcase)
    return render_read_error(t("vendor_management.invoice_ai.too_big")) if file.size > MAX_READ

    pos = VendorManagement::PurchaseOrder.without_blobs.where(project: @project).includes(:vendor,
                                                                                          :po_installments).order(:po_number).to_a
    result = VendorManagement::InvoiceReader.call(file.read, filename: file.original_filename, purchase_orders: pos)
    po = pos.detect { |p| p.id == result.po_id }
    warnings = result.warnings.reject { |w| w == :no_po }.map { |w| t("vendor_management.invoice_ai.warn_#{w}") }
    if po && result.currency && result.currency != po.currency
      warnings << t("vendor_management.invoice_ai.warn_currency", invoice: result.currency,
                                                                  po: po.currency)
    end
    render json: {
      invoice_no: result.invoice_no, invoice_date: result.invoice_date&.iso8601, due_date: result.due_date&.iso8601, amount: result.amount, currency: result.currency,
      po_id: result.po_id, po_label: po && "#{po.po_number} · #{po.vendor&.name}",
      po_reason: result.po_reason && t("vendor_management.invoice_ai.reason_#{result.po_reason}"),
      candidates: result.candidates.map { |id, label, why| { id:, label:, why: t("vendor_management.invoice_ai.cand_#{why}") } },
      warnings:
    }
  rescue VendorManagement::InvoiceReader::Error
    render_read_error(t("vendor_management.invoice_ai.failed"))
  end

  def update
    if @invoice.update(invoice_params)
      redirect_to back_path(@invoice.purchase_order), notice: t("vendor_management.po_invoices.invoice_updated")
    else
      render :edit
    end
  end

  def destroy
    po = @invoice.purchase_order
    @invoice.destroy
    redirect_to back_path(po), notice: t("vendor_management.po_invoices.invoice_deleted", number: @invoice.invoice_no)
  end

  private

  def render_read_error(message)
    render json: { error: message }, status: :unprocessable_entity
  end

  def find_project
    @project = Project.find(params[:project_id])
  end

  def find_invoice
    @invoice = VendorManagement::PoInvoice.joins(:purchase_order).where(vendor_management_purchase_orders: { project_id: @project.id }).find(params[:id])
  end

  def invoice_params
    permitted = params.require(:po_invoice).permit(:invoice_no, :invoice_date, :due_date, :amount, :notes, :installment_id)
    # amounts are typed like "1,000.50": read them the way the PO reader does
    permitted[:amount] = VendorManagement::PoReader::Numbers.money(permitted[:amount]) if permitted.key?(:amount)
    permitted
  end

  def save_files(invoice)
    Array(params[:files]).select { |f| f.respond_to?(:original_filename) }.filter_map do |file|
      record = VendorManagement::PoInvoiceFile.from_upload(file, purchase_order: invoice.purchase_order, invoice:,
                                                                 user: User.current)
      record.save ? nil : "#{file.original_filename}: #{record.errors.full_messages.to_sentence}"
    end
  end

  def back_path(po)
    return vendor_management_vendor_invoices_overview_path if params[:return_to] == "global"
    return projects_vendor_management_vendor_invoices_path(@project) if params[:return_to] == "invoices"

    projects_edit_vendor_management_purchase_order_path(@project, po, anchor: "po-invoices")
  end
end
