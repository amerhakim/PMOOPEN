module VendorManagement
  # The vendor's invoice (PDF or photo) kept with a purchase order, usually uploaded together with the
  # payment it was paid by (po_payment). The file lives in the `data` column; lists load rows with
  # `without_data` so they never pull the bytes. Same file rules as delivery notes.
  class PoInvoiceFile < ApplicationRecord
    self.table_name = "vendor_management_po_invoice_files"

    belongs_to :project
    belongs_to :purchase_order, -> { without_blobs }, class_name: "VendorManagement::PurchaseOrder", inverse_of: :po_invoice_files
    belongs_to :po_payment, class_name: "VendorManagement::PoPayment", optional: true, inverse_of: :invoice_files
    belongs_to :po_invoice, class_name: "VendorManagement::PoInvoice", optional: true, inverse_of: :files
    belongs_to :uploaded_by, class_name: "User"

    validates :filename, presence: true
    validates :byte_size, numericality: { greater_than: 0, less_than_or_equal_to: DeliveryNote::MAX_SIZE }
    validate :allowed_file
    validate :payment_belongs_to_purchase_order
    validate :invoice_belongs_to_purchase_order

    scope :without_data, -> { select(column_names - ["data"]) }

    def self.from_upload(uploaded, purchase_order:, user:, payment: nil, invoice: nil)
      bytes = uploaded.read
      new(project_id: purchase_order.project_id, purchase_order:, po_payment: payment, po_invoice: invoice, uploaded_by: user,
          filename: File.basename(uploaded.original_filename.to_s), content_type: uploaded.content_type,
          byte_size: bytes.bytesize, data: bytes)
    end

    def extension
      File.extname(filename.to_s).downcase
    end

    private

    def allowed_file
      return if filename.blank?

      unless DeliveryNote::ALLOWED_EXTENSIONS.include?(extension)
        errors.add(:filename, :invalid)
        return
      end
      return if data.blank?

      head = data.byteslice(0, 8).to_s.b
      ok = DeliveryNote::SIGNATURES.fetch(extension, []).any? { |sig| head.start_with?(sig.b) }
      errors.add(:base, "#{filename} does not look like a #{extension.delete('.').upcase} file.") unless ok
    end

    def invoice_belongs_to_purchase_order
      return if po_invoice.nil? || po_invoice.purchase_order_id == purchase_order_id

      errors.add(:po_invoice, :invalid)
    end

    def payment_belongs_to_purchase_order
      return if po_payment.nil? || po_payment.purchase_order_id == purchase_order_id

      errors.add(:po_payment, :invalid)
    end
  end
end
