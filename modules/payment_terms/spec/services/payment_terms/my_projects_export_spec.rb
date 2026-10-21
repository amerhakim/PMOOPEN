require "spec_helper"
require "zip"
require "tempfile"

RSpec.describe PaymentTerms::MyProjectsExport do
  shared_let(:project_a) { create(:project, name: "Project A") }
  shared_let(:project_b) { create(:project, name: "Project B") }

  def payments(project, count)
    line = PaymentTerms::ContractLine.create!(project:, name: "Line", component_value: 1000, currency: "QAR")
    Array.new(count) do |i|
      line.payments.create!(description: "Payment #{i}", percent: 10, expected_invoice_date: Date.new(2027, 1, i + 1))
    end
  end

  def sheet_xml(export)
    file = Tempfile.new(["export", ".xlsx"]).tap do |f|
      f.binmode
      f.write(export.call)
      f.flush
    end
    Zip::File.open(file.path) { |zip| zip.read("xl/worksheets/sheet1.xml") }
  end

  it "merges the project's own columns (S/N, Project, O&D, Account Manager, Project Manager) down all of its payment rows" do
    export = described_class.new(
      payments_by_project: { project_a => payments(project_a, 3), project_b => payments(project_b, 1) },
      o_and_ds: {}, account_managers: {}, project_managers: {}
    )
    xml = sheet_xml(export)

    expect(xml.scan(/<mergeCell ref='([A-E])2:\1(\d+)'/).flatten.each_slice(2).map(&:last).uniq).to eq(["4"]) # rows 2..4 = project A's 3 payments
    expect(xml.scan("<mergeCell ").size).to eq(5) # project B has one payment: nothing to merge
  end
end
