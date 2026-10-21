require "spec_helper"
require "caxlsx"
require "tempfile"

RSpec.describe PaymentTerms::PaymentsImport do
  let(:project) { create(:project, enabled_module_names: %w[payment_terms]) }

  def sheet(*rows, headers: PaymentTerms::PaymentsImport::COLUMNS)
    file = Tempfile.new(["payments", ".xlsx"])
    package = Axlsx::Package.new
    package.workbook.add_worksheet(name: "Payments") do |ws|
      ws.add_row(headers)
      rows.each { |r| ws.add_row(r) }
    end
    package.serialize(file.path)
    file
  end

  def run(*rows) = described_class.new(project, sheet(*rows).path).call

  it "creates the contract lines and their payments, working out the amount from the percent and the percent from the amount" do
    result = run(
      ["Implementation", 1000, "SAR", "Advance", 30, nil, "15/11/2026", "Yes", "INV-1", "15/11/2026", "15/12/2026", "No", nil,
       "first"],
      ["Implementation", nil, nil, "Delivery", nil, 700, "15/02/2027", "No", nil, nil, nil, "No", nil, nil]
    )

    expect(result).to be_success
    expect([result.lines_created, result.payments_created, result.skipped]).to eq([1, 2, 0])
    line = PaymentTerms::ContractLine.find_by!(project:, name: "Implementation")
    expect([line.component_value.to_f, line.currency]).to eq([1000.0, "SAR"])
    advance, delivery = line.payments.order(:id)
    expect([advance.percent.to_f, advance.value.to_f, advance.invoiced, advance.invoice_number,
            advance.expected_invoice_date]).to eq([30.0, 300.0, true, "INV-1", Date.new(2026, 11, 15)])
    expect([delivery.percent.to_f, delivery.value.to_f, delivery.invoiced]).to eq([70.0, 700.0, false])
    expect(advance.comments).to eq("first")
  end

  it "adds to a contract line that already has that name (any letter case) instead of creating it again" do
    PaymentTerms::ContractLine.create!(project:, name: "Support", component_value: 500, currency: "QAR")

    result = run(["support", 999, "SAR", "Year 1", 100, nil, "01/01/2027", "No", nil, nil, nil, "No", nil, nil])

    expect(result.lines_created).to eq(0)
    expect(PaymentTerms::ContractLine.where(project:).count).to eq(1)
    expect(PaymentTerms::ContractLine.find_by!(project:, name: "Support").component_value.to_f).to eq(500.0) # an existing line keeps its value
  end

  it "imports nothing when a row has a problem, and lists every problem with its row" do
    result = run(
      ["Implementation", 1000, "QAR", "Fine", 50, nil, "15/11/2026", "No", nil, nil, nil, "No", nil, nil],
      ["", 1000, "QAR", "No line", 50, nil, nil, "No", nil, nil, nil, "No", nil, nil],
      ["Implementation", nil, "EUR", "Bad", "abc", nil, "31/31/2026", "No", nil, nil, nil, "No", nil, nil],
      ["Implementation", nil, nil, "No amount", nil, nil, nil, "No", nil, nil, nil, "No", nil, nil]
    )

    expect(result).not_to be_success
    expect(result.errors.map { |e| e[/\ARow \d+/] }).to eq(["Row 3", "Row 4", "Row 5"])
    expect(result.errors[1]).to include("Currency must be").and include("Percent is not a number").and include("not a date")
    expect(PaymentTerms::ContractLine.where(project:)).to be_empty
    expect(PaymentTerms::Payment.count).to eq(0)
  end

  it "skips a row that is already in the project, so the same sheet can be uploaded twice" do
    row = ["Implementation", 1000, "QAR", "Advance", 30, nil, "15/11/2026", "No", nil, nil, nil, "No", nil, nil]
    run(row)
    again = run(row)

    expect(again).to be_success
    expect([again.payments_created, again.skipped]).to eq([0, 1])
    expect(PaymentTerms::Payment.count).to eq(1)
  end

  it "reads dates, numbers with commas, percent signs and Yes/No in the usual ways" do
    result = run(["Line", "1,000.50", "QAR", "P1", "25%", nil, Date.new(2026, 12, 1), "y", nil, nil, nil, "نعم",
                  Date.new(2026, 12, 20), nil])

    expect(result).to be_success
    payment = PaymentTerms::Payment.last
    expect([payment.percent.to_f, payment.invoiced, payment.collected, payment.actual_collection_date,
            payment.expected_invoice_date]).to eq([25.0, true, true, Date.new(2026, 12, 20), Date.new(2026, 12, 1)])
    expect(payment.value.to_f).to eq(250.13) # 25 % of 1,000.50
  end

  it "says so when the file is not an Excel sheet or has no rows" do
    junk = Tempfile.new(["x", ".xlsx"]).tap do |f|
      f.write("not a spreadsheet")
      f.flush
    end

    expect(described_class.new(project, junk.path).call.errors.first).to include("could not be read")
    expect(described_class.new(project, sheet.path).call.errors).to eq(["The sheet has no payment rows."])
  end

  it "gives a sample sheet that imports as it is" do
    file = Tempfile.new(["sample", ".xlsx"]).tap do |f|
      f.binmode
      f.write(described_class.sample_xlsx)
      f.flush
    end
    result = described_class.new(project, file.path).call

    expect(result).to be_success
    expect(result.payments_created).to eq(3)
  end
end
