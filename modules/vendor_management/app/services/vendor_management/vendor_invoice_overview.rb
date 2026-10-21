module VendorManagement
  # What the Vendor invoices pages show for a set of projects: the invoices (with what is paid and how many files
  # each has), the figures for the cards, and the files that are not attached to an invoice yet.
  class VendorInvoiceOverview
    LIMIT = 1000
    Result = Struct.new(:invoices, :invoice_count, :po_count, :amount_qar, :paid_qar, :balance_qar, :overdue_count, :overdue_qar,
                        :without_file, :without_amount, :loose_files, keyword_init: true)

    def initialize(project_ids)
      @project_ids = Array(project_ids)
    end

    def call
      invoices = PoInvoice.joins(:purchase_order).where(vendor_management_purchase_orders: { project_id: @project_ids })
      rate = ->(col) { PurchaseOrder.qar_value_sql(col, "vendor_management_purchase_orders.currency") }
      paid = "COALESCE((SELECT SUM(a.amount) FROM vendor_management_po_payments a WHERE a.po_invoice_id = vendor_management_po_invoices.id), 0)"
      amount = "vendor_management_po_invoices.amount"
      not_paid = "(#{amount} IS NOT NULL AND #{paid} < #{amount} - 0.005)"
      overdue = invoices.where("vendor_management_po_invoices.due_date < CURRENT_DATE").where(not_paid)
      Result.new(
        invoices: invoices.with_figures.includes(purchase_order: %i[vendor project], installment: [],
                                                 files: []).order(Arel.sql("vendor_management_po_invoices.invoice_date DESC NULLS LAST, vendor_management_po_invoices.id DESC"))
                          .limit(LIMIT).to_a,
        invoice_count: invoices.count,
        po_count: invoices.distinct.count(:purchase_order_id),
        amount_qar: invoices.sum(Arel.sql(rate.call(amount))).to_f.round(2),
        paid_qar: invoices.sum(Arel.sql(rate.call(paid))).to_f.round(2),
        balance_qar: invoices.where.not(amount: nil).sum(Arel.sql(rate.call("GREATEST(#{amount} - #{paid}, 0)"))).to_f.round(2),
        overdue_count: overdue.count,
        overdue_qar: overdue.sum(Arel.sql(rate.call("(#{amount} - #{paid})"))).to_f.round(2),
        without_file: invoices.where("NOT EXISTS (SELECT 1 FROM vendor_management_po_invoice_files f WHERE f.po_invoice_id = vendor_management_po_invoices.id)").count,
        without_amount: invoices.where(amount: nil).count,
        loose_files: PoInvoiceFile.without_data.where(project_id: @project_ids, po_invoice_id: nil).includes(:project,
                                                                                                             :purchase_order, :po_payment, :uploaded_by)
                                  .order(created_at: :desc).limit(LIMIT).to_a
      )
    end
  end
end
