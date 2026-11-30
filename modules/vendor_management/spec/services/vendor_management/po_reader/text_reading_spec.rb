require_relative "../../../spec_helper"

RSpec.describe "Reading a PO that is not on the QDS template (text layer)" do
  let(:quote_text) do
    <<~TEXT
      ACME Quote Number: 00001234
      Quote Created Date: 2/9/2026
      Currency: QAR
      Payment Term: 30 days

      Customer     Some Customer Company                         Issued By:     Acme Trading LLC
      Name:

                                       Parent      Contract          Billing
       Product Number   Description                                                     Start Date      End Date       Quantity
                                       SKU         Number            Frequency
                                                                                        August 24,      August 23,
        VCF-CLD-A       Cloud Foundation                             Annual                                          912.00
                                                                                        2026            2029

                        Site Recovery                                                   August 24,      August 23,
        VCF-SRM                                                      Annual                                          100.00
                        Manager                                                         2026            2029

                                                                                                      Total Price : 3,000,000.50
    TEXT
  end

  it "finds the header facts by their labels" do
    header = VendorManagement::PoReader::GenericHeader.new(quote_text).call
    expect(header).to include("po_number" => "00001234", "issue_date_text" => "2/9/2026", "currency" => "QAR",
                              "supplier_name" => "Acme Trading LLC", "end_user_name" => "Some Customer Company",
                              "payment_terms" => "30 days", "total_value" => 3_000_000.50)
  end

  it "reads the items table from the text, including wrapped descriptions" do
    lines = VendorManagement::PoReader::TextTableParser.new(quote_text).call
    expect(lines.map { |l| [l["part_no"], l["description"], l["quantity"]] }).to eq(
      [["VCF-CLD-A", "Cloud Foundation", 912.0], ["VCF-SRM", "Site Recovery Manager", 100.0]]
    )
  end

  it "reads quantity, unit price and total by the order of the numbers" do
    text = <<~TEXT
      S.No   Part No     Description              Qty     Unit Price      Total Price
      1      AB-100-X    Firewall appliance        2       1,458.00        2,916.00
      2      AB-200-Y    Support, 1 year           3       1,417.50        4,252.50
                                                         Total Amount in USD 7,168.50
    TEXT
    lines = VendorManagement::PoReader::TextTableParser.new(text).call
    expect(lines.map { |l| [l["part_no"], l["quantity"], l["unit_price"], l["line_total"]] }).to eq(
      [["AB-100-X", 2.0, 1458.0, 2916.0], ["AB-200-Y", 3.0, 1417.5, 4252.5]]
    )
  end

  it "handles currency prefixes, wrapped product codes and a negative discount line" do
    text = <<~TEXT
      SN ProductName       Quantity   Description                    Notes     Unit price        Total Price
      1   SFP-PLUS-SR-      16        SFP-PLUS-SR-XCVR                           QAR 658.95        QAR 10,543.20
          XCVR                        Acme SFP+ transceiver
      2   Discount - Acme    1        Discount - Acme                            QAR -500.00       QAR -500.00
                                      One Time Discount
                                                                                 Total        QAR 10,043.20
    TEXT
    lines = VendorManagement::PoReader::TextTableParser.new(text).call
    expect(lines.map { |l| [l["part_no"], l["description"], l["quantity"], l["unit_price"], l["line_total"]] }).to eq(
      [["SFP-PLUS-SR-XCVR", "Acme SFP+ transceiver", 16.0, 658.95, 10_543.2],
       ["Discount - Acme", "One Time Discount", 1.0, -500.0, -500.0]]
    )
  end

  it "keeps every part of a bundle (grouped under the package) instead of one package line" do
    text = <<~TEXT
      Product number       Opt   Description                    PL    Qty      List PrcUD     Offering
      S3V83A                     BUNDLE_MAIN_3Yrs               P6    1        6,000.00       100.00 BD Net
      AAA111                     Server base                    SY    1        50.00          60.00 BD Net
      AAA111               0D1   Factory Integrated             SY    1        0.00           0.00 BD Net
      BBB222                     Memory kit                     SI    2        20.00          20.00 BD Net
    TEXT
    lines = VendorManagement::PoReader::TextTableParser.new(text).call
    expect(lines.map { |l| [l["part_no"], l["description"], l["quantity"], l["line_total"]] }).to eq(
      [["AAA111", "Server base", 1.0, 60.0], ["AAA111", "Factory Integrated (option 0D1)", 1.0, 0.0],
       ["BBB222", "Memory kit", 2.0, 40.0]]
    )
    expect(lines.map { |l| l["section"] }.uniq).to eq(["BUNDLE_MAIN_3Yrs (bundle S3V83A)"])
  end

  it "finds a quote number written as 'Quote: #ABC123'" do
    header = VendorManagement::PoReader::GenericHeader.new("Quotation\nQuote: #SLQ000123\nDate: 06/05/2026\n").call
    expect(header).to include("po_number" => "SLQ000123", "issue_date_text" => "06/05/2026")
  end

  it "reads a two-digit year as 20xx" do
    expect(VendorManagement::PoReader::Numbers.date("25/08/26")).to eq(Date.new(2026, 8, 25))
  end

  it "keeps a percentage like 33.333 as it is (not 33333) when a PO is saved from the review form" do
    creator = VendorManagement::PoReader::Creator.new(import: nil, user: nil, form: {})
    expect(creator.send(:percent_of, "33.333")).to eq(33.333)
    expect(creator.send(:percent_of, "25%")).to eq(25.0)
    expect(creator.send(:percent_of, "150")).to be_nil
    expect(creator.send(:percent_of, "")).to be_nil
  end

  it "enters the PO without VAT when the printed total includes it, and reads terms split around their label" do
    text = <<~TEXT
      01-Jul-2026
      Supplier Name:          Some Supplier Co
      Purchase Order No. QDS/A-DEMO-11/12
      Sub total - SAR         430,000.00

      15% VAT         64,500.00

      Total Amount in SAR       494,500.00

      Part C & Part D - 50% Advance & 50% upon completion requiring confirmation of

      Payment Terms:                         .
      completion from end user.

      Delivery Terms:           Scope of Work as per contract

      End-User Details:
    TEXT
    items = [
      { "section" => nil, "part_no" => nil, "description" => "Passive infrastructure", "quantity" => 1,
        "unit_price" => 130_000.0, "line_total" => 130_000.0 },
      { "section" => nil, "part_no" => nil, "description" => "Professional services", "quantity" => 1, "unit_price" => 300_000.0,
        "line_total" => 300_000.0 }
    ]

    po = VendorManagement::PoReader::Extractor.new(text, parsed_lines: items).call

    expect(po["lines"].map { |l| l["line_total"] }).to eq([130_000.0, 300_000.0])
    expect(po["total_value"]).to eq(430_000.0)
    expect(po["warnings"].join).to include("includes VAT 15%")
    expect(po["installments"].map { |i| i["percent"] }).to eq([50.0, 50.0])
  end

  it "finds a VAT line without a percentage and a total whose digits the scan spaced out" do
    text = <<~TEXT
      Purchase Order No. QDS/A-TST-11/38
      Subtotal Amount in SAR           1,166,666.67
      VAT in SAR             175,000.00
      Total Amount in SAR           1,341 ,666.67
      Payment Terms:                 60 Days
    TEXT
    items = [{ "section" => nil, "part_no" => nil, "description" => "Services", "quantity" => 1, "unit_price" => 1_166_666.67,
               "line_total" => 1_166_666.67 }]

    po = VendorManagement::PoReader::Extractor.new(text, parsed_lines: items).call

    expect(po["total_value"]).to eq(1_166_666.67)
    expect(po["warnings"].join).to include("1341666.67")
  end

  it "drops the summary rows, keeps a table whose rows add up themselves, and takes a bracketed discount off" do
    text = <<~TEXT
      Purchase Order No. QDS/XY-100/382
      Total Amount in QAR        1,300.00
    TEXT
    row = ->(desc, qty, unit, total) {
      { "section" => nil, "part_no" => nil, "description" => desc, "quantity" => qty, "unit_price" => unit,
        "line_total" => total }
    }
    items = [
      row.call("Switch", 2, 500.0, 1_000.0), row.call("Optional licence", 3, 100.0, 300.0), row.call("Cable", 4, 250.0, 1_000.0),
      row.call("One Time Discount", 1, 700.0, 700.0),
      row.call("Sub total", nil, nil, 1_300.0)
    ]

    po = VendorManagement::PoReader::Extractor.new(text, parsed_lines: items).call

    expect(po["lines"].map { |l| l["description"] }).to eq(["Switch", "Optional licence", "Cable"])
    expect(po["discount"]).to eq(700.0)
  end

  it "never calls a model unless one is passed in" do
    po = VendorManagement::PoReader::Extractor.new("Purchase Order No. QDS/X-1/1
Total Amount in QAR  100.00", parsed_lines: []).call

    expect(po["lines"].size).to eq(1)
    expect(po["warnings"].join).not_to include("AI")
  end
end
