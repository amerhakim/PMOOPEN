require_relative "../../spec_helper"

RSpec.describe VendorManagement::PurchaseOrderSummary do
  let(:admin) { create(:admin) }
  let(:project) { create(:project) }
  let(:vendor) { VendorManagement::Vendor.create!(name: "Acme") }

  before do
    VendorManagement::PurchaseOrder.create!(project:, vendor:, currency: "QAR", total_value: 1_000)
    VendorManagement::PurchaseOrder.create!(project:, vendor:, currency: "USD", total_value: 100)
    line = PaymentTerms::ContractLine.create!(project:, name: "Main", component_value: 1_000, currency: "SAR")
    line.payments.create!(description: "Advance", percent: 50, invoiced: true)
    line.payments.create!(description: "Final", percent: 50)
    line.payments.create!(description: "Dropped", percent: 10, cancelled: true)
  end

  it "adds the purchase orders and the project's invoices up in QAR and gives the difference" do
    result = described_class.new(VendorManagement::PurchaseOrder.where(project:), admin).call

    expect(result.po_total).to eq(1_364.0)                       # 1,000 + 100 USD x 3.64
    expect(result.po_count).to eq(2)
    expect(result.paid_total).to eq(0)
    expect(result.remaining_total).to eq(1_364.0)
    expect(result.project_count).to eq(1)                        # the project counts once, however many POs it has
    expect(result.invoice_total).to be_within(0.01).of(970.67)   # 1,000 SAR in QAR, cancelled line left out
    expect(result.invoiced_total).to be_within(0.01).of(485.33)  # only the invoiced half
    expect(result.collected_total).to eq(0)                      # nothing collected from the client yet
    expect(result.collected_count).to eq(0)
    expect(result.difference).to be_within(0.01).of(970.67 - 1_364.0)
  end

  it "leaves the invoice figures out for a user who may not view the project's invoices" do
    user = create(:user)
    result = described_class.new(VendorManagement::PurchaseOrder.where(project:), user).call

    expect(result.po_total).to eq(1_364.0)
    expect(result.invoices_visible?).to be(false)
    expect(result.difference).to be_nil
    expect(result.hidden_project_count).to eq(1)
  end

  it "adds up what was paid to the vendors (in QAR) and what is left" do
    usd = VendorManagement::PurchaseOrder.find_by(project:, currency: "USD")
    usd.po_payments.create!(paid_on: Date.current, amount: 40)
    qar = VendorManagement::PurchaseOrder.find_by(project:, currency: "QAR")
    qar.po_payments.create!(paid_on: Date.current, amount: 250)

    result = described_class.new(VendorManagement::PurchaseOrder.where(project:), admin).call

    expect(result.paid_total).to eq(395.6) # 250 + 40 USD x 3.64
    expect(result.payment_count).to eq(2)
    expect(result.remaining_total).to eq(968.4) # 1,364 - 395.60
  end

  it "adds up the invoices the client has paid (collected), in QAR" do
    PaymentTerms::Payment.find_by(description: "Advance").update!(invoiced: true, collected: true)

    result = described_class.new(VendorManagement::PurchaseOrder.where(project:), admin).call

    expect(result.collected_total).to be_within(0.01).of(485.33) # the Advance half of 1,000 SAR
    expect(result.collected_count).to eq(1)
  end
end
