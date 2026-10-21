class CreateVendorManagementPoInvoiceFiles < ActiveRecord::Migration[8.1]
  def change
    # The vendor's invoice (PDF or photo) kept with a purchase order, usually uploaded together with the
    # payment it was paid by. Stored as bytes in the row, like delivery notes and a PO's quotation file.
    create_table :vendor_management_po_invoice_files do |t|
      t.references :project, null: false, foreign_key: { on_delete: :cascade }
      t.references :purchase_order, null: false,
                                    foreign_key: { to_table: :vendor_management_purchase_orders, on_delete: :cascade }
      t.references :po_payment, null: true, foreign_key: { to_table: :vendor_management_po_payments, on_delete: :nullify }
      t.references :uploaded_by, null: false, foreign_key: { to_table: :users }
      t.string :filename, null: false
      t.string :content_type
      t.bigint :byte_size, null: false, default: 0
      t.binary :data, null: false
      t.timestamps
    end
  end
end
