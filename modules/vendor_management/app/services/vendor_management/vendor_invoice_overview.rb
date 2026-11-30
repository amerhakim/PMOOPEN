module VendorManagement
  # What the Vendor invoices pages show for a set of projects: the invoices (with what is paid and how many files
  # each has), the figures for the cards, and the files that are not attached to an invoice yet.
  #
  # Built for a lot of data: the figures for the cards come from ONE pass over the invoices (the payments are summed
  # once per invoice in a single join, not once per figure), only LIMIT invoices are loaded, and the projects stay a
  # sub-query in the SQL.
  class VendorInvoiceOverview
    LIMIT = 1000
    Result = Struct.new(:invoices, :invoice_count, :po_count, :amount_qar, :paid_qar, :balance_qar, :overdue_count, :overdue_qar,
                        :without_file, :without_amount, :loose_files, keyword_init: true)

    # `project_ids`: a Project relation (kept as a sub-query) or a list of ids
    def initialize(project_ids)
      @project_ids = project_ids.respond_to?(:to_sql) ? project_ids.select(:id) : Array(project_ids)
    end

    def call
      invoices = PoInvoice.joins(:purchase_order).where(vendor_management_purchase_orders: { project_id: @project_ids })
      totals = totals_row
      Result.new(
        invoices: invoices.with_figures.includes(purchase_order: %i[vendor project], installment: [],
                                                 files: []).order(Arel.sql("vendor_management_po_invoices.invoice_date DESC NULLS LAST, vendor_management_po_invoices.id DESC"))
                          .limit(LIMIT).to_a,
        invoice_count: totals["invoice_count"].to_i,
        po_count: totals["po_count"].to_i,
        amount_qar: totals["amount_qar"].to_f.round(2),
        paid_qar: totals["paid_qar"].to_f.round(2),
        balance_qar: totals["balance_qar"].to_f.round(2),
        overdue_count: totals["overdue_count"].to_i,
        overdue_qar: totals["overdue_qar"].to_f.round(2),
        without_file: totals["without_file"].to_i,
        without_amount: totals["without_amount"].to_i,
        loose_files: PoInvoiceFile.without_data.where(project_id: @project_ids, po_invoice_id: nil).includes(:project,
                                                                                                             :purchase_order, :po_payment, :uploaded_by)
                                  .order(created_at: :desc).limit(LIMIT).to_a
      )
    end

    private

    def project_sql
      return @project_ids.to_sql if @project_ids.respond_to?(:to_sql)

      @project_ids.empty? ? "NULL" : @project_ids.map(&:to_i).join(",")
    end

    def totals_row
      rate = ->(expr) { PurchaseOrder.qar_value_sql(expr, "po.currency") }
      paid = "COALESCE(p.paid, 0)"
      unpaid = "(i.amount IS NOT NULL AND #{paid} < i.amount - 0.005)"
      overdue = "(i.due_date < CURRENT_DATE AND #{unpaid})"
      sql = <<~SQL.squish
        SELECT COUNT(*) AS invoice_count,
               COUNT(DISTINCT i.purchase_order_id) AS po_count,
               COALESCE(SUM(#{rate.call('i.amount')}), 0) AS amount_qar,
               COALESCE(SUM(#{rate.call(paid)}), 0) AS paid_qar,
               COALESCE(SUM(#{rate.call("GREATEST(i.amount - #{paid}, 0)")}) FILTER (WHERE i.amount IS NOT NULL), 0) AS balance_qar,
               COUNT(*) FILTER (WHERE #{overdue}) AS overdue_count,
               COALESCE(SUM(#{rate.call("(i.amount - #{paid})")}) FILTER (WHERE #{overdue}), 0) AS overdue_qar,
               COUNT(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM vendor_management_po_invoice_files f WHERE f.po_invoice_id = i.id)) AS without_file,
               COUNT(*) FILTER (WHERE i.amount IS NULL) AS without_amount
        FROM vendor_management_po_invoices i
        JOIN vendor_management_purchase_orders po ON po.id = i.purchase_order_id
        LEFT JOIN (SELECT po_invoice_id, SUM(amount) AS paid FROM vendor_management_po_payments
                   WHERE po_invoice_id IS NOT NULL GROUP BY po_invoice_id) p ON p.po_invoice_id = i.id
        WHERE po.project_id IN (#{project_sql})
      SQL
      ActiveRecord::Base.connection.select_one(sql)
    end
  end
end
