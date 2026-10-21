module VendorManagement
  # A vendor's invoice against a purchase order: its number, dates and amount, the schedule line it belongs to,
  # its files and the payments made against it. `amount` is what the invoice says (empty until entered); what was
  # paid is the sum of the payments linked to it.
  class PoInvoice < ApplicationRecord
    self.table_name = "vendor_management_po_invoices"

    belongs_to :purchase_order, -> { without_blobs }, class_name: "VendorManagement::PurchaseOrder", inverse_of: :po_invoices
    belongs_to :installment, class_name: "VendorManagement::PoInstallment", optional: true, inverse_of: :po_invoices
    belongs_to :created_by, class_name: "User", optional: true
    has_many :payments, class_name: "VendorManagement::PoPayment", dependent: :nullify,
                        inverse_of: :po_invoice
    has_many :files, -> {
      without_data
    }, class_name: "VendorManagement::PoInvoiceFile", foreign_key: "po_invoice_id", dependent: :delete_all, inverse_of: :po_invoice

    before_validation { self.invoice_no = invoice_no.to_s.strip }
    after_update :rename_payments, if: :saved_change_to_invoice_no?

    validates :invoice_no, presence: true
    validate :invoice_no_unique_in_po
    validates :amount, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
    validate :installment_belongs_to_purchase_order

    # Rows for lists with what is paid and how many files they have, worked out in the database.
    scope :with_figures, lambda {
      select("#{table_name}.*",
             "COALESCE((SELECT SUM(a.amount) FROM vendor_management_po_payments a WHERE a.po_invoice_id = #{table_name}.id), 0) AS paid_total",
             "(SELECT COUNT(*) FROM vendor_management_po_invoice_files f WHERE f.po_invoice_id = #{table_name}.id) AS files_count")
    }

    def paid
      has_attribute?(:paid_total) ? self[:paid_total].to_d : payments.sum(:amount)
    end

    def file_count
      has_attribute?(:files_count) ? self[:files_count].to_i : files.unscope(:select).count
    end

    def balance
      amount && (amount - paid)
    end

    # amount_missing | unpaid | partially_paid | paid
    def payment_state
      return "amount_missing" if amount.nil?
      return "unpaid" if paid.zero?

      paid >= amount - 0.005 ? "paid" : "partially_paid"
    end

    def overdue?
      due_date.present? && due_date < Date.current && %w[unpaid partially_paid].include?(payment_state)
    end

    private

    def rename_payments
      payments.update_all(invoice_no:)
    end

    def invoice_no_unique_in_po
      return if invoice_no.blank? || purchase_order_id.blank?

      taken = self.class.where(purchase_order_id:).where("LOWER(BTRIM(invoice_no)) = ?",
                                                         invoice_no.downcase).where.not(id:).exists?
      errors.add(:invoice_no, :taken) if taken
    end

    def installment_belongs_to_purchase_order
      return if installment.nil? || installment.purchase_order_id == purchase_order_id

      errors.add(:installment, :invalid)
    end
  end
end
