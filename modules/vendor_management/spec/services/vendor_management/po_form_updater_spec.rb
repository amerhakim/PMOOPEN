require_relative "../../spec_helper"

RSpec.describe VendorManagement::PoFormUpdater do
  let(:project) { create(:project) }
  let(:vendor) { VendorManagement::Vendor.create!(name: "Acme Supplies", status: "active") }
  let(:po) { VendorManagement::PurchaseOrder.create!(project:, vendor:, po_number: "FORM-UPD-1", currency: "QAR") }
  let!(:line) do
    po.po_line_items.create!(description: "Firewall", item_type: "hardware", quantity: 2, unit_price: 100, delivered_to_qds: true)
  end
  let!(:other) { po.po_line_items.create!(description: "Support", item_type: "hardware", quantity: 1, unit_price: 50) }

  def form(overrides = {})
    base = VendorManagement::PoFormUpdater.form_for(po)["pos"].first
    lines = base["lines"].each_with_index.to_h { |l, i| [i.to_s, l.transform_keys(&:to_s).transform_values { |v| v.to_s }] }
    { "0" => { "po_number" => base["po_number"], "vendor_id" => vendor.id.to_s, "currency" => "QAR", "lines" => lines,
               "installments" => {} }.merge(overrides) }
  end

  it "builds the review-style form data from a saved PO, with an empty row to add a line" do
    data = described_class.form_for(po)["pos"].first
    expect(data["po_number"]).to eq("FORM-UPD-1")
    expect(data["lines"].map { |l| l["id"] }).to eq([line.id, other.id, nil])
  end

  it "changes lines in place (keeping delivery flags), deletes ticked ones, adds new ones and applies the discount" do
    f = form("discount" => "10")
    f["0"]["lines"]["0"].merge!("quantity" => "3")
    f["0"]["lines"]["1"]["skip"] = "1"
    f["0"]["lines"]["2"].merge!("description" => "Cable", "quantity" => "2", "unit_price" => "5")

    result = described_class.new(po, f).call

    expect(result.errors).to be_empty
    expect(line.reload.quantity).to eq(3)
    expect(line.delivered_to_qds?).to be(true)
    expect(VendorManagement::PoLineItem.exists?(other.id)).to be(false)
    expect(po.reload.po_line_items.pluck(:description)).to contain_exactly("Firewall", "Cable")
    expect(po.total_value).to eq((3 * 100) + (2 * 5) - 10)
  end

  it "reports a validation error instead of raising" do
    result = described_class.new(po, form("po_number" => "")).call
    expect(result.errors).not_to be_empty
  end
end
