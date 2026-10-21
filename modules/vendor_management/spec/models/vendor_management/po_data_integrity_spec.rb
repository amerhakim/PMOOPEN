require_relative "../../spec_helper"

RSpec.describe "Purchase order data integrity and reporting views" do
  let(:project) { create(:project) }
  let(:user) { create(:user) }
  let(:vendor) { VendorManagement::Vendor.create!(name: "Acme") }
  let(:conn) { ActiveRecord::Base.connection }

  def po!(attrs = {})
    VendorManagement::PurchaseOrder.create!({ project:, vendor:, currency: "QAR", total_value: 100 }.merge(attrs))
  end

  describe "PO number" do
    it "is stored trimmed" do
      expect(po!(po_number: "  QDS/X-1/1 ").reload.po_number).to eq("QDS/X-1/1")
    end

    it "cannot be repeated, whatever the case or spacing, even if the validation is bypassed" do
      po!(po_number: "QDS/X-2/1")
      clash = VendorManagement::PurchaseOrder.new(project: create(:project), vendor:, currency: "QAR", total_value: 1,
                                                  po_number: "qds/x-2/1 ")
      expect(clash).not_to be_valid
      expect { clash.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe "files stored in the rows" do
    it "loads purchase orders for lists without the quotation file's bytes" do
      po = po!
      po.update_columns(quotation_file_filename: "q.pdf", quotation_file_content_type: "application/pdf",
                        quotation_file_data: "%PDF-1.4 big".b)

      listed = VendorManagement::PurchaseOrder.without_blobs.find(po.id)

      expect(listed.has_attribute?(:quotation_file_data)).to be(false)
      expect(listed.quotation_file_attached?).to be(true)
      expect(listed.total_value).to eq(100)
      expect(VendorManagement::PurchaseOrder.find(po.id).quotation_file_data).to start_with("%PDF")
    end

    it "points files and payments at the purchase order without the bytes" do
      po = po!
      po.update_columns(quotation_file_filename: "q.pdf", quotation_file_data: "x".b)
      note = VendorManagement::DeliveryNote.create!(project:, purchase_order: po, uploaded_by: user, filename: "n.pdf",
                                                    content_type: "application/pdf", byte_size: 5, data: "%PDF-")

      expect(VendorManagement::DeliveryNote.find(note.id).purchase_order.has_attribute?(:quotation_file_data)).to be(false)
    end

    it "deletes a purchase order's invoice files with it, and keeps delivery notes (unlinked)" do
      po = po!
      VendorManagement::PoInvoiceFile.create!(project:, purchase_order: po, uploaded_by: user, filename: "i.pdf",
                                              content_type: "application/pdf", byte_size: 5, data: "%PDF-")
      note = VendorManagement::DeliveryNote.create!(project:, purchase_order: po, uploaded_by: user, filename: "n.pdf",
                                                    content_type: "application/pdf", byte_size: 5, data: "%PDF-")

      po.destroy

      expect(VendorManagement::PoInvoiceFile.count).to eq(0)
      expect(note.reload.purchase_order_id).to be_nil
    end
  end

  describe "database guarantees" do
    it "refuses values the application never allows" do
      po = po!
      refused = lambda do |pattern, &change|
        expect do
          ActiveRecord::Base.transaction(requires_new: true, &change)
        end.to raise_error(ActiveRecord::StatementInvalid, pattern)
      end

      refused.call(/chk_vm_po_currency/) { po.update_columns(currency: "EUR") }
      refused.call(/chk_vm_po_status/) { po.update_columns(status: "lost") }
      refused.call(/chk_vm_po_amounts/) { po.update_columns(total_value: -1) }
      refused.call(/chk_vm_po_payment_amount/) { po.po_payments.build(paid_on: Date.current, amount: 0).save!(validate: false) }
    end
  end

  describe "report views" do
    before do
      @usd = po!(po_number: "R-USD", currency: "USD", total_value: 1_000)
      pay = @usd.po_payments.create!(paid_on: Date.current, amount: 250, invoice_no: "I-1")
      @usd.po_payments.create!(paid_on: Date.current, amount: 50)
      VendorManagement::PoInvoiceFile.create!(project:, purchase_order: @usd, po_payment: pay, uploaded_by: user,
                                              filename: "i.pdf", content_type: "application/pdf", byte_size: 5, data: "%PDF-")
      VendorManagement::DeliveryNote.create!(project:, purchase_order: @usd, uploaded_by: user, filename: "n.pdf",
                                             content_type: "application/pdf", byte_size: 5, data: "%PDF-")
      line = PaymentTerms::ContractLine.create!(project:, name: "Main", component_value: 2_000, currency: "SAR")
      line.payments.create!(description: "A", percent: 50, invoiced: true, collected: true)
      line.payments.create!(description: "B", percent: 50)
    end

    it "gives one row per purchase order with QAR values, payments, files and notes" do
      row = conn.select_one("SELECT * FROM vendor_management_po_report WHERE purchase_order_id = #{@usd.id}")

      expect(row["project_name"]).to eq(project.name)
      expect(row["vendor_name"]).to eq("Acme")
      expect(row["total_value_qar"].to_f).to eq(3_640.0)
      expect(row["total_paid_qar"].to_f).to eq(1_092.0) # 300 USD
      expect(row["remaining_qar"].to_f).to eq(2_548.0)
      expect(row["payment_status"]).to eq("partially_paid")
      expect([row["payments_count"], row["payments_with_invoice_file"], row["invoice_files"],
              row["delivery_notes"]]).to eq([2, 1, 1, 1])
    end

    it "gives one row per payment" do
      rows = conn.select_all("SELECT * FROM vendor_management_payment_report WHERE purchase_order_id = #{@usd.id} ORDER BY amount").to_a

      expect(rows.map do |r|
        [r["amount"].to_f, r["amount_qar"].to_f, r["invoice_files"]]
      end).to eq([[50.0, 182.0, 0], [250.0, 910.0, 1]])
    end

    it "gives one row per project, matching the figures on the purchase orders cards" do
      row = conn.select_one("SELECT * FROM vendor_management_project_report WHERE project_id = #{project.id}")
      cards = VendorManagement::PurchaseOrderSummary.new(VendorManagement::PurchaseOrder.where(project:), create(:admin)).call

      expect(row["po_total_qar"].to_f).to be_within(0.01).of(cards.po_total)
      expect(row["paid_to_vendors_qar"].to_f).to be_within(0.01).of(cards.paid_total)
      expect(row["project_invoices_qar"].to_f).to be_within(0.01).of(cards.invoice_total)
      expect(row["invoiced_qar"].to_f).to be_within(0.01).of(cards.invoiced_total)
      expect(row["collected_qar"].to_f).to be_within(0.01).of(cards.collected_total)
      expect(row["difference_qar"].to_f).to be_within(0.01).of(cards.difference)
    end
  end
end
