class CreateVendorManagementPoInvoices < ActiveRecord::Migration[8.1]
  RATES = { "USD" => 3.64, "SAR" => 0.970667, "OMR" => 9.46684 }.freeze

  def up
    # The vendor's invoice as a record of its own: what it says (number, dates, amount), the schedule line it
    # belongs to, its files, and the payments made against it. Until now only a payment's "invoice no." existed.
    create_table :vendor_management_po_invoices do |t|
      t.references :purchase_order, null: false,
                                    foreign_key: { to_table: :vendor_management_purchase_orders, on_delete: :cascade }
      t.references :installment, null: true, foreign_key: { to_table: :vendor_management_po_installments, on_delete: :nullify }
      t.string :invoice_no, null: false
      t.date :invoice_date
      t.date :due_date
      t.decimal :amount, precision: 15, scale: 2 # as printed on the invoice; empty = not entered yet
      t.text :notes
      t.references :created_by, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end
    execute "CREATE UNIQUE INDEX index_vm_po_invoices_on_po_and_number ON vendor_management_po_invoices (purchase_order_id, lower(btrim(invoice_no)))"
    execute "ALTER TABLE vendor_management_po_invoices ADD CONSTRAINT chk_vm_po_invoice_amount CHECK (amount IS NULL OR amount >= 0)"
    add_index :vendor_management_po_invoices, :due_date, name: "index_vm_po_invoices_on_due_date"

    add_reference :vendor_management_po_payments, :po_invoice, null: true,
                                                               foreign_key: { to_table: :vendor_management_po_invoices, on_delete: :nullify }
    add_reference :vendor_management_po_invoice_files, :po_invoice, null: true,
                                                                    foreign_key: { to_table: :vendor_management_po_invoices, on_delete: :cascade }

    qar = ->(col) { "(CASE #{col} #{RATES.map { |c, r| "WHEN '#{c}' THEN #{r}" }.join(' ')} ELSE 1 END)" }
    execute <<~SQL
      CREATE OR REPLACE VIEW vendor_management_invoice_report AS
      SELECT i.id AS invoice_id, i.invoice_no, i.invoice_date, i.due_date, i.purchase_order_id, po.po_number, po.project_id, pr.name AS project_name,
             po.vendor_id, v.name AS vendor_name, po.currency, i.amount,
             COALESCE(pay.paid, 0) AS paid,
             CASE WHEN i.amount IS NULL THEN NULL ELSE i.amount - COALESCE(pay.paid, 0) END AS balance,
             CASE WHEN i.amount IS NULL THEN 'amount_missing' WHEN COALESCE(pay.paid, 0) = 0 THEN 'unpaid'
                  WHEN COALESCE(pay.paid, 0) >= i.amount - 0.005 THEN 'paid' ELSE 'partially_paid' END AS payment_state,
             (i.due_date < CURRENT_DATE AND i.amount IS NOT NULL AND COALESCE(pay.paid, 0) < i.amount - 0.005) AS overdue,
             ROUND(i.amount * #{qar.call('po.currency')}, 2) AS amount_qar,
             ROUND(COALESCE(pay.paid, 0) * #{qar.call('po.currency')}, 2) AS paid_qar,
             COALESCE(f.files, 0) AS files, i.installment_id, i.created_at
      FROM vendor_management_po_invoices i
      JOIN vendor_management_purchase_orders po ON po.id = i.purchase_order_id
      JOIN projects pr ON pr.id = po.project_id
      JOIN vendor_management_vendors v ON v.id = po.vendor_id
      LEFT JOIN (SELECT po_invoice_id, SUM(amount) AS paid FROM vendor_management_po_payments WHERE po_invoice_id IS NOT NULL GROUP BY po_invoice_id) pay ON pay.po_invoice_id = i.id
      LEFT JOIN (SELECT po_invoice_id, COUNT(*) AS files FROM vendor_management_po_invoice_files WHERE po_invoice_id IS NOT NULL GROUP BY po_invoice_id) f ON f.po_invoice_id = i.id
    SQL
  end

  def down
    execute "DROP VIEW IF EXISTS vendor_management_invoice_report"
    remove_reference :vendor_management_po_invoice_files, :po_invoice, foreign_key: { to_table: :vendor_management_po_invoices }
    remove_reference :vendor_management_po_payments, :po_invoice, foreign_key: { to_table: :vendor_management_po_invoices }
    drop_table :vendor_management_po_invoices
  end
end
