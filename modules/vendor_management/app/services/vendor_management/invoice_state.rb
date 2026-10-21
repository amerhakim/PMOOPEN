module VendorManagement
  # [[label key, css class], ...] for the pills of an invoice: its payment state, and overdue when it is.
  class InvoiceState
    CLASSES = { "amount_missing" => "", "unpaid" => "warn", "partially_paid" => "info", "paid" => "good" }.freeze

    def self.pills(invoice)
      pills = [[invoice.payment_state, CLASSES.fetch(invoice.payment_state)]]
      pills << ["overdue", "bad"] if invoice.overdue?
      pills
    end
  end
end
