require_relative "../../spec_helper"

# In-app notifications of the custom modules: the notice carrier, who receives what, the bell's visibility rule,
# and the daily jobs of Payment Terms and Vendor management.
RSpec.describe "Module notifications" do
  let(:manager_role) do
    create(:project_role, name: "Project Manager", permissions: %i[view_vendor_management view_payment_terms])
  end
  let(:reader_role) { create(:project_role, name: "Reader", permissions: %i[view_vendor_management view_payment_terms]) }
  let(:manager) { create(:user) }
  let(:reader) { create(:user) }
  let(:outsider) { create(:user) }
  let(:project) do
    create(:project, enabled_module_names: %w[vendor_management payment_terms]).tap do |p|
      create(:member, project: p, user: manager, roles: [manager_role])
      create(:member, project: p, user: reader, roles: [reader_role])
    end
  end
  let(:vendor) { VendorManagement::Vendor.create!(name: "Acme Systems") }
  let(:po) { VendorManagement::PurchaseOrder.create!(project:, vendor:, po_number: "QDS/T/1", total_value: 1000, currency: "QAR") }

  def notices_for(user) = Notification.where(recipient: user, resource_type: "ModuleNotice")

  describe ModuleNotices::Deliver do
    it "puts one notification in each recipient's bell, once, and marks it as already mailed" do
      payment_like = po
      args = { kind: "vendor_invoice_overdue", subject: payment_like, project:, title: "Overdue",
               url: "/projects/#{project.identifier}", recipients: [manager, reader] }

      expect(described_class.call(**args)).to eq(2)
      expect(described_class.call(**args)).to eq(0)
      n = notices_for(manager).first
      expect([n.reason, n.read_ian, n.mail_alert_sent, n.mail_reminder_sent]).to eq(["subscribed", false, true, true])
      expect(ModuleNotice.count).to eq(1)
    end
  end

  describe ModuleNotices::Recipients do
    it "keeps the people with the named roles who have the notification on, and counts a missing settings row as on" do
      expect(described_class.for(project, setting: :vendor_invoice_due, roles: ["Project Manager"],
                                          permission: :view_vendor_management)).to eq([manager])

      NotificationSetting.where(user: manager).update_all(vendor_invoice_due: false)
      expect(described_class.for(project, setting: :vendor_invoice_due, roles: ["Project Manager"],
                                          permission: :view_vendor_management)).to be_empty
      expect(described_class.for(project, setting: :vendor_po_payment_due, roles: ["Project Manager"],
                                          permission: :view_vendor_management)).to eq([manager])

      NotificationSetting.where(user: manager).delete_all
      expect(described_class.for(project, setting: :vendor_invoice_due, roles: ["Project Manager"],
                                          permission: :view_vendor_management)).to eq([manager])
    end
  end

  describe "what the bell shows (Notification.visible)" do
    it "lists a notice to its recipient while they may see the module, and to nobody else" do
      ModuleNotices::Deliver.call(kind: "vendor_invoice_due", subject: po, project:, title: "Due", url: "/x",
                                  recipients: [manager])
      expect(Notification.visible(manager).where(resource_type: "ModuleNotice").count).to eq(1)
      expect(Notification.visible(reader).count).to eq(0)

      project.enabled_modules.where(name: "vendor_management").destroy_all
      expect(Notification.visible(manager.reload).where(resource_type: "ModuleNotice").count).to eq(0)
    end
  end

  describe VendorManagement::CreateDueNotificationsJob do
    def invoice(number, amount: 100, due: Date.current - 2)
      VendorManagement::PoInvoice.create!(purchase_order: po, invoice_no: number, amount:, due_date: due)
    end

    it "tells the managers about an overdue or soon-due invoice that is not paid in full, once" do
      overdue = invoice("OVERDUE")
      soon = invoice("SOON", due: Date.current + 2)
      invoice("LATER", due: Date.current + 20)
      invoice("NO-AMOUNT", amount: nil)
      paid = invoice("PAID")
      po.po_payments.create!(paid_on: Date.current, amount: 100, po_invoice: paid)

      described_class.perform_now
      described_class.perform_now

      expect(ModuleNotice.where(kind: "vendor_invoice_overdue").pluck(:subject_id)).to eq([overdue.id])
      expect(ModuleNotice.where(kind: "vendor_invoice_due").pluck(:subject_id)).to eq([soon.id])
      expect(notices_for(manager).count).to eq(2)
      expect(notices_for(reader).count).to eq(0)
      expect(ModuleNotice.first.url).to start_with("/projects/#{project.identifier}/vendor_management/purchase_orders/#{po.id}")
    end

    it "tells about a payment-schedule installment that is due and not covered by the payments so far" do
      first = po.po_installments.create!(description: "30% on order", amount: 300, due_on: Date.current - 10)
      second = po.po_installments.create!(description: "70% on delivery", amount: 700, due_on: Date.current + 1)
      po.po_payments.create!(paid_on: Date.current, amount: 300)

      described_class.perform_now

      expect(ModuleNotice.where(kind: "vendor_po_payment_due").pluck(:subject_id)).to eq([second.id])
      expect(first).to be_present
    end

    it "leaves cancelled purchase orders alone and respects the switch in the notification settings" do
      invoice("OVERDUE")
      NotificationSetting.where(user: manager).update_all(vendor_invoice_due: false)
      described_class.perform_now
      expect(notices_for(manager)).to be_empty

      NotificationSetting.where(user: manager).update_all(vendor_invoice_due: true)
      po.update_columns(status: "cancelled")
      ModuleNotice.delete_all
      described_class.perform_now
      expect(ModuleNotice.count).to eq(0)
    end
  end

  describe PaymentTerms::CreateInvoiceOverdueNotificationsJob do
    let(:line) { PaymentTerms::ContractLine.create!(project:, name: "Implementation", component_value: 1000) }

    def payment(**attrs)
      PaymentTerms::Payment.create!({ contract_line: line, description: "Payment",
                                      percent: 50 }.merge(attrs))
    end

    it "tells the managers about an invoice whose expected date passed, and about a collection that is overdue" do
      late_invoice = payment(expected_invoice_date: Date.current - 5, invoiced: false)
      late_collection = payment(expected_invoice_date: Date.current - 20, invoiced: true, collected: false,
                                expected_collection_date: Date.current - 3)
      payment(expected_invoice_date: Date.current + 5, invoiced: false)
      payment(expected_invoice_date: Date.current - 5, invoiced: true, collected: true,
              expected_collection_date: Date.current - 3)

      described_class.perform_now
      described_class.perform_now

      expect(ModuleNotice.where(kind: "payment_terms_invoice_overdue").pluck(:subject_id)).to eq([late_invoice.id])
      expect(ModuleNotice.where(kind: "payment_terms_collection_overdue").pluck(:subject_id)).to eq([late_collection.id])
      expect(notices_for(manager).count).to eq(2)
      expect(notices_for(reader).count).to eq(0)
    end
  end
end
