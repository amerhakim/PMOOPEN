class CreateModuleNotices < ActiveRecord::Migration[8.1]
  # In-app notifications of the custom modules (Payment Terms, Vendor management). The bell of the system only
  # knows work packages, so each event gets a small "notice" record carrying its text and the page to open;
  # the notification points at it. One row per (kind, subject).
  def up
    create_table :module_notices do |t|
      t.references :project, null: false, foreign_key: { on_delete: :cascade }, index: true
      t.string :kind, null: false
      t.string :subject_type
      t.bigint :subject_id
      t.string :title, null: false
      t.string :url, null: false
      t.date :due_on
      t.timestamps
    end
    add_index :module_notices, %i[kind subject_type subject_id], unique: true, name: "index_module_notices_on_kind_and_subject"

    add_column :notification_settings, :payment_terms_collection_overdue, :boolean, default: true, null: false
    add_column :notification_settings, :vendor_invoice_due, :boolean, default: true, null: false
    add_column :notification_settings, :vendor_po_payment_due, :boolean, default: true, null: false

    # the overdue-invoice notifications created before this table existed pointed at the payment itself, which the bell
    # could not show: move them onto notices (keeps who got them and whether they were read)
    execute <<~SQL.squish
      INSERT INTO module_notices (project_id, kind, subject_type, subject_id, title, url, due_on, created_at, updated_at)
      SELECT pr.id, 'payment_terms_invoice_overdue', 'PaymentTerms::Payment', p.id,
             'Invoice overdue: ' || COALESCE(NULLIF(BTRIM(p.description), ''), 'payment'),
             '/projects/' || pr.identifier || '/payment_terms', p.expected_invoice_date, MIN(n.created_at), now()
      FROM notifications n
      JOIN payment_terms_payments p ON p.id = n.resource_id
      JOIN payment_terms_contract_lines l ON l.id = p.contract_line_id
      JOIN projects pr ON pr.id = l.project_id
      WHERE n.resource_type = 'PaymentTerms::Payment'
      GROUP BY pr.id, p.id
    SQL
    execute <<~SQL.squish
      UPDATE notifications n SET resource_type = 'ModuleNotice', resource_id = mn.id
      FROM module_notices mn
      WHERE n.resource_type = 'PaymentTerms::Payment' AND mn.kind = 'payment_terms_invoice_overdue'
        AND mn.subject_type = 'PaymentTerms::Payment' AND mn.subject_id = n.resource_id
    SQL
    # whatever still points at a payment (its line or project is gone) cannot be shown any more
    execute "DELETE FROM notifications WHERE resource_type = 'PaymentTerms::Payment'"
  end

  def down
    execute <<~SQL.squish
      UPDATE notifications n SET resource_type = 'PaymentTerms::Payment', resource_id = mn.subject_id
      FROM module_notices mn
      WHERE n.resource_type = 'ModuleNotice' AND n.resource_id = mn.id AND mn.subject_type = 'PaymentTerms::Payment'
    SQL
    execute "DELETE FROM notifications WHERE resource_type = 'ModuleNotice'"
    remove_column :notification_settings, :vendor_po_payment_due
    remove_column :notification_settings, :vendor_invoice_due
    remove_column :notification_settings, :payment_terms_collection_overdue
    drop_table :module_notices
  end
end
