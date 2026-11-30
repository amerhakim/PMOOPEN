require "spec_helper"

# A quote whose columns are "Item Code | Description | QTY | Unit Price | Ext Price": the last column used to be unknown,
# so every amount moved one column to the left (the quantity became the unit price).
RSpec.describe VendorManagement::PoReader::TextTableParser do
  let(:text) { Rails.root.join("modules/vendor_management/spec/fixtures/quote_ext_price_text.txt").read }
  let(:parser) { described_class.new(text) }
  let(:lines) { parser.call }

  def line(part) = lines.find { |l| l["part_no"] == part }

  it "reads quantity, unit price and line total from their own columns" do
    expect(line("XX-TRAY-ID-24").values_at("quantity", "unit_price", "line_total")).to eq([4.0, 117.5, 470.0])
    expect(line("ACMT-SM-LC-70").values_at("quantity", "unit_price", "line_total")).to eq([18.0, 241.5, 4347.0])
  end

  it "does not take the end of a wrapped description, '0199)', for an amount" do
    expect(line("LIC-5504-32PC").values_at("quantity", "unit_price", "line_total")).to eq([2.0, 5118.4, 10_236.8])
  end

  it "keeps a product code apart from the description that starts right after it" do
    expect(lines.map { |l| l["part_no"] }).to include("BD-5504AC-32PC")
    expect(lines.map { |l| l["part_no"] }.compact.map(&:length).max).to be < 25
  end

  it "leaves out the items listed under an Optional heading and says which" do
    expect(lines.map { |l| l["part_no"] }).not_to include("SUB-V900-AS-DEMO")
    expect(parser.tap(&:call).optional_skipped).to eq(["SUB-V900-AS-DEMO"])
  end

  it "reads the printed discount between the net total and the grand total" do
    po = VendorManagement::PoReader::Extractor.new(text, client: nil, parsed_lines: lines).call

    expect(po["total_value"]).to eq(77_000.0)
    expect(po["discount"]).to eq(466.1)
    expect(po["lines"].sum { |l| l["line_total"] }).to eq(77_466.1)
  end
end
