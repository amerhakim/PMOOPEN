class AddPaymentTermsProjectArchivedSetting < ActiveRecord::Migration[8.1]
  def change
    add_column :notification_settings, :payment_terms_project_archived, :boolean, default: true, null: false
  end
end
