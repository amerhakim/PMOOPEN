class HardenVendorManagementPoData < ActiveRecord::Migration[8.1]
  # What a QAR is worth in each currency (pegged); fixed copy of VendorManagement::PurchaseOrder::QAR_RATES for the views
  RATES = { "USD" => 3.64, "SAR" => 0.970667, "OMR" => 9.46684 }.freeze

  def up
    # 1. a PO number with stray spaces ("QDS/DEMO-100/650 ") is the same number: store it trimmed, and let the
    #    database itself refuse a second PO with the same number (the model already does, this closes the race)
    execute "UPDATE vendor_management_purchase_orders SET po_number = btrim(po_number) WHERE po_number <> btrim(po_number)"
    execute "CREATE UNIQUE INDEX index_vm_purchase_orders_on_normalized_po_number ON vendor_management_purchase_orders (lower(btrim(po_number)))"

    # 2. delivery statuses are derived from the lines' delivery flags; a few were left stale
    %w[qds customer].each do |who|
      execute <<~SQL
        UPDATE vendor_management_purchase_orders p SET delivery_status_#{who} = CASE
          WHEN NOT EXISTS (SELECT 1 FROM vendor_management_po_line_items l WHERE l.purchase_order_id = p.id) THEN 'not_delivered'
          WHEN NOT EXISTS (SELECT 1 FROM vendor_management_po_line_items l WHERE l.purchase_order_id = p.id AND NOT l.delivered_to_#{who}) THEN 'delivered'
          WHEN NOT EXISTS (SELECT 1 FROM vendor_management_po_line_items l WHERE l.purchase_order_id = p.id AND l.delivered_to_#{who}) THEN 'not_delivered'
          ELSE 'partially_delivered' END
        WHERE delivery_status_#{who} IS DISTINCT FROM CASE
          WHEN NOT EXISTS (SELECT 1 FROM vendor_management_po_line_items l WHERE l.purchase_order_id = p.id) THEN 'not_delivered'
          WHEN NOT EXISTS (SELECT 1 FROM vendor_management_po_line_items l WHERE l.purchase_order_id = p.id AND NOT l.delivered_to_#{who}) THEN 'delivered'
          WHEN NOT EXISTS (SELECT 1 FROM vendor_management_po_line_items l WHERE l.purchase_order_id = p.id AND l.delivered_to_#{who}) THEN 'not_delivered'
          ELSE 'partially_delivered' END
      SQL
    end

    # 3. values the application already guarantees, now guaranteed by the database too (reports can rely on them)
    execute "ALTER TABLE vendor_management_purchase_orders ADD CONSTRAINT chk_vm_po_currency CHECK (currency IN ('QAR','SAR','OMR','USD'))"
    execute "ALTER TABLE vendor_management_purchase_orders ADD CONSTRAINT chk_vm_po_status CHECK (status IN ('draft','pending_approval','approved','active','closed','cancelled'))"
    execute "ALTER TABLE vendor_management_purchase_orders ADD CONSTRAINT chk_vm_po_delivery_status CHECK (delivery_status_qds IN ('not_delivered','partially_delivered','delivered') AND delivery_status_customer IN ('not_delivered','partially_delivered','delivered'))"
    execute "ALTER TABLE vendor_management_purchase_orders ADD CONSTRAINT chk_vm_po_amounts CHECK (total_value >= 0 AND discount >= 0 AND total_paid >= 0)"
    execute "ALTER TABLE vendor_management_po_payments ADD CONSTRAINT chk_vm_po_payment_amount CHECK (amount > 0)"
    execute "ALTER TABLE vendor_management_po_invoice_files ADD CONSTRAINT chk_vm_invoice_file_size CHECK (byte_size > 0)"
    execute "ALTER TABLE vendor_management_delivery_notes ADD CONSTRAINT chk_vm_delivery_note_size CHECK (byte_size > 0)"

    # 4. what reports filter and sort by
    add_index :vendor_management_po_payments, :paid_on, name: "index_vm_po_payments_on_paid_on"
    add_index :vendor_management_purchase_orders, :issue_date, name: "index_vm_purchase_orders_on_issue_date"
    add_index :vendor_management_purchase_orders, :status, name: "index_vm_purchase_orders_on_status"
    add_index :vendor_management_po_invoice_files, %i[project_id created_at],
              name: "index_vm_po_invoice_files_on_project_and_created"
    add_index :vendor_management_delivery_notes, %i[project_id created_at], name: "index_vm_delivery_notes_on_project_and_created"

    # 5. report views (read-only): one row per purchase order, per payment, and per project, in QAR as well
    qar = ->(currency_col) { "(CASE #{currency_col} #{RATES.map { |c, r| "WHEN '#{c}' THEN #{r}" }.join(' ')} ELSE 1 END)" }

    execute <<~SQL
      CREATE OR REPLACE VIEW vendor_management_po_report AS
      SELECT po.id AS purchase_order_id, po.po_number, po.o_and_d, po.project_id, pr.name AS project_name, pr.identifier AS project_identifier,
             pr.active AS project_active, po.vendor_id, v.name AS vendor_name, po.issue_date, po.status, po.currency,
             #{qar.call('po.currency')} AS qar_rate,
             po.total_value, po.discount, po.total_paid, po.remaining_in_po,
             ROUND(po.total_value * #{qar.call('po.currency')}, 2) AS total_value_qar,
             ROUND(po.total_paid * #{qar.call('po.currency')}, 2) AS total_paid_qar,
             ROUND(po.remaining_in_po * #{qar.call('po.currency')}, 2) AS remaining_qar,
             CASE WHEN po.total_paid = 0 THEN 'not_invoiced' WHEN po.remaining_in_po <= 0 THEN 'paid' ELSE 'partially_paid' END AS payment_status,
             po.delivery_status_qds, po.delivery_status_customer,
             COALESCE(pay.payments_count, 0) AS payments_count, COALESCE(pay.payments_with_invoice, 0) AS payments_with_invoice_file,
             COALESCE(inv.invoice_files, 0) AS invoice_files, COALESCE(dn.delivery_notes, 0) AS delivery_notes,
             po.created_at, po.updated_at
      FROM vendor_management_purchase_orders po
      JOIN projects pr ON pr.id = po.project_id
      JOIN vendor_management_vendors v ON v.id = po.vendor_id
      LEFT JOIN (SELECT p.purchase_order_id, COUNT(*) AS payments_count,
                        COUNT(*) FILTER (WHERE EXISTS (SELECT 1 FROM vendor_management_po_invoice_files f WHERE f.po_payment_id = p.id)) AS payments_with_invoice
                 FROM vendor_management_po_payments p GROUP BY p.purchase_order_id) pay ON pay.purchase_order_id = po.id
      LEFT JOIN (SELECT purchase_order_id, COUNT(*) AS invoice_files FROM vendor_management_po_invoice_files GROUP BY purchase_order_id) inv ON inv.purchase_order_id = po.id
      LEFT JOIN (SELECT purchase_order_id, COUNT(*) AS delivery_notes FROM vendor_management_delivery_notes WHERE purchase_order_id IS NOT NULL GROUP BY purchase_order_id) dn ON dn.purchase_order_id = po.id
    SQL

    execute <<~SQL
      CREATE OR REPLACE VIEW vendor_management_payment_report AS
      SELECT a.id AS payment_id, a.purchase_order_id, po.po_number, po.project_id, pr.name AS project_name, po.vendor_id, v.name AS vendor_name,
             a.paid_on, a.invoice_no, a.description, po.currency, a.amount,
             ROUND(a.amount * #{qar.call('po.currency')}, 2) AS amount_qar,
             (SELECT COUNT(*) FROM vendor_management_po_invoice_files f WHERE f.po_payment_id = a.id) AS invoice_files,
             a.created_at
      FROM vendor_management_po_payments a
      JOIN vendor_management_purchase_orders po ON po.id = a.purchase_order_id
      JOIN projects pr ON pr.id = po.project_id
      JOIN vendor_management_vendors v ON v.id = po.vendor_id
    SQL

    execute <<~SQL
      CREATE OR REPLACE VIEW vendor_management_project_report AS
      SELECT pr.id AS project_id, pr.name AS project_name, pr.identifier AS project_identifier, pr.active AS project_active,
             COALESCE(po.po_count, 0) AS po_count, COALESCE(po.po_total_qar, 0) AS po_total_qar, COALESCE(po.paid_qar, 0) AS paid_to_vendors_qar,
             COALESCE(po.po_total_qar, 0) - COALESCE(po.paid_qar, 0) AS remaining_in_po_qar,
             COALESCE(inv.invoices_qar, 0) AS project_invoices_qar, COALESCE(inv.invoiced_qar, 0) AS invoiced_qar, COALESCE(inv.collected_qar, 0) AS collected_qar,
             COALESCE(inv.invoices_qar, 0) - COALESCE(po.po_total_qar, 0) AS difference_qar
      FROM projects pr
      LEFT JOIN (SELECT project_id, COUNT(*) AS po_count, SUM(total_value * #{qar.call('currency')}) AS po_total_qar, SUM(total_paid * #{qar.call('currency')}) AS paid_qar
                 FROM vendor_management_purchase_orders GROUP BY project_id) po ON po.project_id = pr.id
      LEFT JOIN (SELECT cl.project_id, SUM(p.value * #{qar.call('cl.currency')}) AS invoices_qar,
                        SUM(p.value * #{qar.call('cl.currency')}) FILTER (WHERE p.invoiced) AS invoiced_qar,
                        SUM(p.value * #{qar.call('cl.currency')}) FILTER (WHERE p.collected) AS collected_qar
                 FROM payment_terms_payments p JOIN payment_terms_contract_lines cl ON cl.id = p.contract_line_id
                 WHERE NOT p.cancelled GROUP BY cl.project_id) inv ON inv.project_id = pr.id
      WHERE po.project_id IS NOT NULL OR inv.project_id IS NOT NULL
    SQL
  end

  def down
    execute "DROP VIEW IF EXISTS vendor_management_project_report"
    execute "DROP VIEW IF EXISTS vendor_management_payment_report"
    execute "DROP VIEW IF EXISTS vendor_management_po_report"
    remove_index :vendor_management_delivery_notes, name: "index_vm_delivery_notes_on_project_and_created"
    remove_index :vendor_management_po_invoice_files, name: "index_vm_po_invoice_files_on_project_and_created"
    remove_index :vendor_management_purchase_orders, name: "index_vm_purchase_orders_on_status"
    remove_index :vendor_management_purchase_orders, name: "index_vm_purchase_orders_on_issue_date"
    remove_index :vendor_management_po_payments, name: "index_vm_po_payments_on_paid_on"
    execute "ALTER TABLE vendor_management_delivery_notes DROP CONSTRAINT chk_vm_delivery_note_size"
    execute "ALTER TABLE vendor_management_po_invoice_files DROP CONSTRAINT chk_vm_invoice_file_size"
    execute "ALTER TABLE vendor_management_po_payments DROP CONSTRAINT chk_vm_po_payment_amount"
    %w[chk_vm_po_amounts chk_vm_po_delivery_status chk_vm_po_status chk_vm_po_currency].each do |name|
      execute "ALTER TABLE vendor_management_purchase_orders DROP CONSTRAINT #{name}"
    end
    execute "DROP INDEX index_vm_purchase_orders_on_normalized_po_number"
  end
end
