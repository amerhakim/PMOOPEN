module VendorManagement
  # A single payment made to the vendor against a PO's total value --
  # an open, repeatable list (not a fixed "first/second invoice" pair)
  # so procurement can record however many installments actually happen.
  # PurchaseOrder#total_paid/#remaining_in_po are cached sums recomputed
  # whenever a payment is added or removed (see the callbacks below).
  class PoPayment < ApplicationRecord
    self.table_name = "vendor_management_po_payments"

    belongs_to :purchase_order, -> { without_blobs }, class_name: "VendorManagement::PurchaseOrder", inverse_of: :po_payments
    belongs_to :po_invoice, class_name: "VendorManagement::PoInvoice", optional: true, inverse_of: :payments

    # the vendor's invoice(s) uploaded with this payment; they stay with the PO if the payment is removed
    has_many :invoice_files,
             class_name: "VendorManagement::PoInvoiceFile",
             dependent: :nullify,
             inverse_of: :po_payment

    before_validation { self.invoice_no = po_invoice.invoice_no if po_invoice }
    validate :invoice_belongs_to_purchase_order

    validates :amount, numericality: { greater_than: 0 }
    validates :paid_on, presence: true

    after_destroy :recompute_purchase_order_totals
    after_save :recompute_purchase_order_totals

    private

    def invoice_belongs_to_purchase_order
      return if po_invoice.nil? || po_invoice.purchase_order_id == purchase_order_id

      errors.add(:po_invoice, :invalid)
    end

    def recompute_purchase_order_totals
      purchase_order.recompute_payment_totals!
    end
  end
end
