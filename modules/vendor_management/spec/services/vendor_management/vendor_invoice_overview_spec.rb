require_relative "../../spec_helper"

RSpec.describe VendorManagement::VendorInvoiceOverview do
  let(:project) { create(:project) }
  let(:other_project) { create(:project) }
  let(:user) { create(:user) }
  let(:vendor) { VendorManagement::Vendor.create!(name: "Acme") }
  let(:po) { VendorManagement::PurchaseOrder.create!(project:, vendor:, total_value: 1000, currency: "QAR") }

  def file_for(purchase_order, invoice: nil, name: "inv.pdf")
    VendorManagement::PoInvoiceFile.create!(project_id: purchase_order.project_id, purchase_order:, po_invoice: invoice, uploaded_by: user,
                                            filename: name, content_type: "application/pdf", byte_size: 10, data: "%PDF-1.4")
  end

  it "adds up the invoices: amounts, what is paid, what is left, what is overdue and what has no file" do
    a = VendorManagement::PoInvoice.create!(purchase_order: po, invoice_no: "A", amount: 100, due_date: Date.current - 3)
    b = VendorManagement::PoInvoice.create!(purchase_order: po, invoice_no: "B", amount: 50)
    VendorManagement::PoInvoice.create!(purchase_order: po, invoice_no: "C")
    po.po_payments.create!(paid_on: Date.current, amount: 40, po_invoice: a)
    po.po_payments.create!(paid_on: Date.current, amount: 50, po_invoice: b)
    file_for(po, invoice: a)

    result = described_class.new([project.id]).call

    expect(result.invoice_count).to eq(3)
    expect(result.po_count).to eq(1)
    expect(result.amount_qar).to eq(150)
    expect(result.paid_qar).to eq(90)
    expect(result.balance_qar).to eq(60)
    expect(result.overdue_count).to eq(1)
    expect(result.overdue_qar).to eq(60)
    expect(result.without_file).to eq(2)
    expect(result.without_amount).to eq(1)
    expect(result.invoices.map(&:invoice_no)).to match_array(%w[A B C])
  end

  it "lists files that are not attached to an invoice" do
    inv = VendorManagement::PoInvoice.create!(purchase_order: po, invoice_no: "A")
    file_for(po, invoice: inv)
    file_for(po, name: "statement.pdf")

    expect(described_class.new([project.id]).call.loose_files.map(&:filename)).to eq(["statement.pdf"])
  end

  it "only looks at the projects given" do
    other_po = VendorManagement::PurchaseOrder.create!(project: other_project, vendor:, total_value: 5)
    VendorManagement::PoInvoice.create!(purchase_order: other_po, invoice_no: "Z", amount: 5)

    expect(described_class.new([project.id]).call.invoice_count).to eq(0)
    expect(described_class.new([project.id, other_project.id]).call.invoice_count).to eq(1)
  end
end
