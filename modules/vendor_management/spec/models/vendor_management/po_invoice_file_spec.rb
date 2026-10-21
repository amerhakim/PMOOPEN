require_relative "../../spec_helper"

RSpec.describe VendorManagement::PoInvoiceFile do
  let(:project) { create(:project) }
  let(:user) { create(:user) }
  let(:vendor) { VendorManagement::Vendor.create!(name: "Acme") }
  let(:po) { VendorManagement::PurchaseOrder.create!(project:, vendor:, total_value: 100) }
  let(:payment) { po.po_payments.create!(paid_on: Date.current, amount: 40, invoice_no: "INV-1") }

  def upload(content, name, type = "application/pdf")
    Struct.new(:read, :original_filename, :content_type).new(content, name, type)
  end

  it "keeps a vendor invoice with the PO, linked to the payment it was uploaded with" do
    record = described_class.from_upload(upload("%PDF-1.4 test", "inv.pdf"), purchase_order: po, payment:, user:)
    expect(record.save).to be(true)
    expect(record.project_id).to eq(project.id)
    expect(po.reload.po_invoice_files.map(&:po_payment_id)).to eq([payment.id])
  end

  it "refuses a file that is not what its extension says, and a type that is not allowed" do
    fake = described_class.from_upload(upload("just text", "inv.pdf"), purchase_order: po, user:)
    expect(fake).not_to be_valid
    exe = described_class.from_upload(upload("MZ", "inv.exe", "application/octet-stream"), purchase_order: po, user:)
    expect(exe).not_to be_valid
  end

  it "refuses a payment of another purchase order" do
    other = VendorManagement::PurchaseOrder.create!(project:, vendor:, total_value: 5)
    other_payment = other.po_payments.create!(paid_on: Date.current, amount: 1)
    record = described_class.from_upload(upload("%PDF-1.4", "inv.pdf"), purchase_order: po, payment: other_payment, user:)
    expect(record).not_to be_valid
  end

  it "stays with the PO when the payment is removed, and goes with the PO" do
    described_class.from_upload(upload("%PDF-1.4 test", "inv.pdf"), purchase_order: po, payment:, user:).save!
    payment.destroy
    expect(po.reload.po_invoice_files.first.po_payment_id).to be_nil
    po.destroy
    expect(described_class.count).to eq(0)
  end
end
