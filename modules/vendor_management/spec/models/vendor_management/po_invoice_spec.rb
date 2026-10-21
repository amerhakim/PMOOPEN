require_relative "../../spec_helper"

RSpec.describe VendorManagement::PoInvoice do
  let(:project) { create(:project) }
  let(:user) { create(:user) }
  let(:vendor) { VendorManagement::Vendor.create!(name: "Acme") }
  let(:po) { VendorManagement::PurchaseOrder.create!(project:, vendor:, total_value: 1000) }

  def upload(content, name, type = "application/pdf")
    Struct.new(:read, :original_filename, :content_type).new(content, name, type)
  end

  def invoice(number = "INV-1", **attrs)
    described_class.create!({ purchase_order: po, invoice_no: number }.merge(attrs))
  end

  it "needs a number, and the number is unique within its PO ignoring case and spaces" do
    expect(described_class.new(purchase_order: po)).not_to be_valid
    invoice("INV-1")
    expect(described_class.new(purchase_order: po, invoice_no: " inv-1 ")).not_to be_valid
    other = VendorManagement::PurchaseOrder.create!(project:, vendor:, total_value: 5)
    expect(described_class.new(purchase_order: other, invoice_no: "INV-1")).to be_valid
  end

  it "refuses a negative amount and a schedule line of another PO" do
    expect(described_class.new(purchase_order: po, invoice_no: "A", amount: -1)).not_to be_valid
    other = VendorManagement::PurchaseOrder.create!(project:, vendor:, total_value: 5)
    line = other.po_installments.create!(description: "x", amount: 1)
    expect(described_class.new(purchase_order: po, invoice_no: "A", installment: line)).not_to be_valid
  end

  describe "payment state" do
    it "walks from amount missing to paid as payments are linked" do
      inv = invoice("S", amount: nil)
      expect(inv.payment_state).to eq("amount_missing")
      inv.update!(amount: 100)
      expect(inv.payment_state).to eq("unpaid")
      po.po_payments.create!(paid_on: Date.current, amount: 40, po_invoice: inv)
      expect(inv.reload.payment_state).to eq("partially_paid")
      expect(inv.balance).to eq(60)
      po.po_payments.create!(paid_on: Date.current, amount: 60, po_invoice: inv)
      expect(inv.reload.payment_state).to eq("paid")
    end

    it "is overdue only when unpaid or partly paid and past its due date" do
      expect(invoice("O1", amount: 10, due_date: Date.current - 1)).to be_overdue
      expect(invoice("O2", amount: 10, due_date: Date.current + 1)).not_to be_overdue
      paid = invoice("O3", amount: 10, due_date: Date.current - 1)
      po.po_payments.create!(paid_on: Date.current, amount: 10, po_invoice: paid)
      expect(paid.reload).not_to be_overdue
    end

    it "gives the same figures from the list scope as from the record" do
      inv = invoice("F", amount: 50)
      po.po_payments.create!(paid_on: Date.current, amount: 20, po_invoice: inv)
      VendorManagement::PoInvoiceFile.from_upload(upload("%PDF-1.4 a", "a.pdf"), purchase_order: po, invoice: inv, user:).save!
      row = described_class.with_figures.find(inv.id)
      expect([row.paid, row.file_count, row.balance]).to eq([20, 1, 30])
    end
  end

  describe "its payments" do
    it "carry the invoice number, follow a rename, and stay when the invoice is deleted" do
      inv = invoice("OLD")
      payment = po.po_payments.create!(paid_on: Date.current, amount: 5, po_invoice: inv)
      expect(payment.invoice_no).to eq("OLD")
      inv.update!(invoice_no: "NEW")
      expect(payment.reload.invoice_no).to eq("NEW")
      inv.destroy
      expect(payment.reload.po_invoice_id).to be_nil
    end

    it "must belong to the same PO" do
      inv = invoice("X")
      other = VendorManagement::PurchaseOrder.create!(project:, vendor:, total_value: 5)
      expect(other.po_payments.new(paid_on: Date.current, amount: 1, po_invoice: inv)).not_to be_valid
    end
  end

  it "deletes its files with it but not the delivery notes of the PO" do
    inv = invoice("D")
    VendorManagement::PoInvoiceFile.from_upload(upload("%PDF-1.4 a", "a.pdf"), purchase_order: po, invoice: inv, user:).save!
    VendorManagement::DeliveryNote.create!(project_id: project.id, purchase_order: po, uploaded_by: user, filename: "dn.pdf",
                                           content_type: "application/pdf", byte_size: 8, data: "%PDF-1.4 ")
    inv.destroy
    expect(VendorManagement::PoInvoiceFile.where(purchase_order_id: po.id).count).to eq(0)
    expect(VendorManagement::DeliveryNote.where(purchase_order_id: po.id).count).to eq(1)
  end

  describe VendorManagement::InvoiceBackfill do
    it "creates one invoice per payment invoice number, links the payments and the payment files, and is idempotent" do
      a = po.po_payments.create!(paid_on: Date.current, amount: 5, invoice_no: "B-1")
      po.po_payments.create!(paid_on: Date.current, amount: 6, invoice_no: " b-1 ")
      po.po_payments.create!(paid_on: Date.current, amount: 7, invoice_no: "B-2")
      po.po_payments.create!(paid_on: Date.current, amount: 8)
      VendorManagement::PoInvoiceFile.from_upload(upload("%PDF-1.4 a", "receipt.pdf"), purchase_order: po, payment: a,
                                                                                       user:).save!

      plan = described_class.call(dry_run: true, project:)
      expect(plan.invoices).to eq(2)
      expect(VendorManagement::PoInvoice.count).to eq(0)

      result = described_class.call(project:)
      expect([result.invoices, result.payments, result.files]).to eq([2, 3, 1])
      expect(po.po_payments.where(po_invoice_id: nil).pluck(:invoice_no)).to eq([nil])
      expect(VendorManagement::PoInvoiceFile.find_by(filename: "receipt.pdf").po_invoice_id).to eq(po.po_invoices.find_by(invoice_no: "B-1").id)

      again = described_class.call(project:)
      expect([again.invoices, again.payments, again.files]).to eq([0, 0, 0])
    end
  end
end
