class CreateVendorManagementCustomerDocuments < ActiveRecord::Migration[8.1]
  def change
    # Files a project keeps from its customer: the contract, the customer's LPO (local purchase order) and anything
    # else that belongs with them. Stored as bytes in the row, like delivery notes and quotation files.
    create_table :vendor_management_customer_documents do |t|
      t.references :project, null: false, foreign_key: true
      t.references :uploaded_by, null: false, foreign_key: { to_table: :users }
      t.string :kind, null: false, default: "contract"
      t.string :reference
      t.string :filename, null: false
      t.string :content_type
      t.bigint :byte_size, null: false, default: 0
      t.binary :data, null: false
      t.timestamps
    end
  end
end
