module VendorManagement
  # One-time step after the invoices table exists: every distinct invoice number found on a PO's payments becomes
  # an invoice record (amount left empty: it is not known), the payments are linked to it, and an invoice file
  # that has no payment but carries the invoice number in its name (e.g. "Invoice - Invoice303.pdf") is attached.
  # Safe to run again (it only adds what is missing). `dry_run: true` changes nothing and returns the plan.
  class InvoiceBackfill
    Result = Struct.new(:invoices, :payments, :files, :lines, keyword_init: true)

    def self.call(dry_run: false, project: nil)
      new(dry_run:, project:).call
    end

    def initialize(dry_run:, project:)
      @dry_run = dry_run
      @project = project
    end

    def call
      result = Result.new(invoices: 0, payments: 0, files: 0, lines: [])
      scope = PoPayment.where(po_invoice_id: nil).where.not(invoice_no: [nil, ""])
      scope = scope.where(purchase_order_id: PurchaseOrder.where(project: @project).select(:id)) if @project
      scope.group_by { |p| [p.purchase_order_id, p.invoice_no.to_s.strip.downcase] }.each do |(po_id, _key), payments|
        number = payments.first.invoice_no.to_s.strip
        invoice = PoInvoice.where(purchase_order_id: po_id).where("LOWER(BTRIM(invoice_no)) = ?", number.downcase).first
        if invoice.nil?
          result.invoices += 1
          result.lines << "PO #{po_id}: new invoice #{number} for #{payments.size} payment(s)"
          unless @dry_run
            invoice = PoInvoice.create!(purchase_order_id: po_id, invoice_no: number, created_by: nil,
                                        notes: "Created from the invoice number of its payments; enter the date and the amount.")
          end
        end
        result.payments += payments.size
        payments.each { |p| p.update_columns(po_invoice_id: invoice.id, invoice_no: invoice.invoice_no) } if invoice && !@dry_run
      end
      attach_payment_files(result)
      attach_orphan_files(result)
      result
    end

    private

    # A file uploaded with a payment is that payment's vendor invoice: it also belongs to the payment's invoice.
    def attach_payment_files(result)
      files = PoInvoiceFile.without_data.where(po_invoice_id: nil).where.not(po_payment_id: nil)
      files = files.where(project_id: @project.id) if @project
      files.includes(:po_payment).each do |file|
        invoice_id = file.po_payment&.po_invoice_id
        next unless invoice_id || (@dry_run && file.po_payment&.invoice_no.present?)

        result.files += 1
        result.lines << "file #{file.filename} (of a payment) -> its invoice"
        PoInvoiceFile.where(id: file.id).update_all(po_invoice_id: invoice_id) if invoice_id && !@dry_run
      end
    end

    def attach_orphan_files(result)
      files = PoInvoiceFile.without_data.where(po_invoice_id: nil, po_payment_id: nil)
      files = files.where(project_id: @project.id) if @project
      files.each do |file|
        digits = file.filename[/invoice\D{0,3}0*(\d+)/i, 1]
        next if digits.blank?

        invoice = PoInvoice.where(purchase_order_id: file.purchase_order_id).detect do |i|
          i.invoice_no.to_s[/0*(\d+)\z/, 1] == digits
        end
        next unless invoice

        result.files += 1
        result.lines << "file #{file.filename} -> invoice #{invoice.invoice_no}"
        PoInvoiceFile.where(id: file.id).update_all(po_invoice_id: invoice.id) unless @dry_run
      end
    end
  end
end
