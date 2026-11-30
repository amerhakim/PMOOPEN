require_relative "../../spec_helper"

RSpec.describe VendorManagement::InvoiceReader do
  let(:project) { create(:project) }
  let(:vendor) { VendorManagement::Vendor.create!(name: "Bluewave IT Network Distribution") }
  let(:other_vendor) { VendorManagement::Vendor.create!(name: "Contoso Delta Technology") }
  let!(:po_a) { VendorManagement::PurchaseOrder.create!(project:, vendor:, po_number: "QDS/A-TST-11/34", total_value: 1000) }
  let!(:po_b) { VendorManagement::PurchaseOrder.create!(project:, vendor:, po_number: "QDS/A-TST-11/340", total_value: 500) }
  let!(:po_c) { VendorManagement::PurchaseOrder.create!(project:, vendor: other_vendor, po_number: "QDS/TST-200/370", total_value: 90) }
  let(:pos) { VendorManagement::PurchaseOrder.without_blobs.includes(:vendor, :po_installments).to_a }
  let(:text) do
    <<~T
      TAX INVOICE
      Bluewave IT Network Distribution FZ LLC
      Invoice No: INV-2026-0451
      Invoice Date: 12-Oct-2026
      Due Date: 11/11/2026
      PO Ref: QDS/A-TST-11/34
      Sub Total 1,000,000.00
      VAT 15% 150,000.00
      Grand Total SAR 1,150,000.00
    T
  end

  def read(text, name: "scan.pdf") = described_class.parse(text, filename: name, purchase_orders: pos)

  it "reads the number, the dates (day first, four-digit years), the amount and the currency" do
    r = read(text)
    expect([r.invoice_no, r.invoice_date, r.due_date, r.amount,
            r.currency]).to eq(["INV-2026-0451", Date.new(2026, 10, 12), Date.new(2026, 11, 11), 1_150_000.0, "SAR"])
  end

  it "takes the grand total, not the sub total or the VAT" do
    expect(read("Invoice No: A1\nSub Total 900.00\nVAT 135.00\nAmount Due 1,035.00\n").amount).to eq(1035.0)
    expect(read("Invoice No: A1\nSub Total 900.00\nTotal 1,035.00\n").amount).to eq(1035.0)
  end

  it "finds the purchase order by the number printed on the invoice, and never mixes /34 with /340" do
    expect(read(text).po_id).to eq(po_a.id)
    expect(read(text).po_reason).to eq(:po_number)
    expect(read(text.sub("QDS/A-TST-11/34", "QDS/A-TST-11/340")).po_id).to eq(po_b.id)
  end

  it "does not guess between several purchase orders of the same vendor, and offers them" do
    r = read(text.sub("PO Ref: QDS/A-TST-11/34\n", ""))
    expect(r.po_id).to be_nil
    expect(r.candidates.map(&:first)).to contain_exactly(po_a.id, po_b.id)
    expect(r.warnings).to include(:no_po)
  end

  it "suggests the only purchase order of a vendor when the number is not printed" do
    r = read("Contoso Delta Technology\nInvoice No: 77\nGrand Total 90.00\n")
    expect([r.po_id, r.po_reason]).to eq([po_c.id, :only_po_of_vendor])
  end

  it "uses the amount of a payment-schedule line to tell two purchase orders of a vendor apart" do
    po_b.po_installments.create!(description: "50%", amount: 250)
    r = read("Bluewave IT Network Distribution\nInvoice No: 9\nTotal Amount Due 250.00\n")
    expect([r.po_id, r.po_reason]).to eq([po_b.id, :installment_amount])
  end

  it "falls back to the file name for the number and says what it could not find" do
    r = read("hello", name: "Invoice303.pdf")
    expect(r.invoice_no).to eq("Invoice303")
    expect(r.warnings).to include(:no_amount, :no_po, :little_text)
  end

  it "refuses what it cannot read" do
    expect { described_class.call("MZ", filename: "x.exe", purchase_orders: pos) }.to raise_error(described_class::Error)
  end
end
