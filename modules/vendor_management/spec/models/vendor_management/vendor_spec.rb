require_relative "../../spec_helper"

RSpec.describe VendorManagement::Vendor do
  it "requires a name" do
    vendor = described_class.new(status: "active")
    expect(vendor).not_to be_valid
    expect(vendor.errors[:name]).to be_present
  end

  it "defaults are valid with just a name" do
    vendor = described_class.new(name: "Acme Supplies", status: "active")
    expect(vendor).to be_valid
  end

  it "rejects an unknown status" do
    vendor = described_class.new(name: "Acme Supplies", status: "bogus")
    expect(vendor).not_to be_valid
    expect(vendor.errors[:status]).to be_present
  end

  it "stores and reads back multiple categories" do
    vendor = described_class.create!(name: "Acme Supplies", status: "active", category_list: %w[Hardware Software])
    expect(vendor.reload.category_list).to contain_exactly("Hardware", "Software")
  end

  it "ignores categories outside the known list" do
    vendor = described_class.create!(name: "Acme Supplies", status: "active", category_list: ["Hardware", "Not A Category"])
    expect(vendor.reload.category_list).to contain_exactly("Hardware")
  end

  it "replaces the category list on update rather than accumulating" do
    vendor = described_class.create!(name: "Acme Supplies", status: "active", category_list: ["Hardware"])
    vendor.update!(category_list: ["Managed Services"])
    expect(vendor.reload.category_list).to contain_exactly("Managed Services")
  end

  describe "categories and country" do
    let(:vendor) { described_class.create!(name: "Acme") }

    it "offers Hardware, Software, Managed Services, Consulting and Outsourcing" do
      expect(described_class::CATEGORIES).to eq(["Hardware", "Software", "Managed Services", "Consulting", "Outsourcing"])
    end

    it "reads older or looser spellings of a category" do
      vendor.update!(category_list: ["Service", "out sourcing", "hardware", "Nonsense"])
      expect(vendor.category_list).to contain_exactly("Managed Services", "Outsourcing", "Hardware")
    end

    it "keeps a country that is not in the list available when editing, and trims it when saving" do
      expect(VendorManagement::Countries::NAMES).to include("Qatar", "Saudi Arabia", "Oman", "United Arab Emirates")
      expect(VendorManagement::Countries.options_for("Dubai")).to start_with("Dubai", "Afghanistan")
      expect(VendorManagement::Countries.options_for("Qatar").first).to eq("Afghanistan")
      vendor.update!(country: "  Saudi Arabia ")
      expect(vendor.reload.country).to eq("Saudi Arabia")
    end
  end

  describe ".with_po_stats" do
    let(:project) { create(:project) }
    let(:other_project) { create(:project) }
    let(:vendor) { described_class.create!(name: "Acme") }
    let(:idle) { described_class.create!(name: "Idle") }

    before do
      VendorManagement::PurchaseOrder.create!(project:, vendor:, currency: "QAR", total_value: 1_000)
      VendorManagement::PurchaseOrder.create!(project:, vendor:, currency: "USD", total_value: 100)
      VendorManagement::PurchaseOrder.create!(project:, vendor:, currency: "SAR", total_value: 375)
      VendorManagement::PurchaseOrder.create!(project: other_project, vendor:, currency: "QAR", total_value: 5_000)
      idle
    end

    it "counts the purchase orders and adds them up in Qatari riyals, for the projects given only" do
      row = described_class.with_po_stats(Project.where(id: project.id)).find(vendor.id)
      expect(row.po_count).to eq(3)
      expect(row.total_qar.to_f).to be_within(0.01).of(1_000 + 364 + 364) # 100 USD = 364 QAR, 375 SAR = 364 QAR

      expect(described_class.with_po_stats(Project.where(id: project.id)).find(idle.id).po_count).to eq(0)
      expect(described_class.with_po_stats(Project.where(id: [project.id, other_project.id])).find(vendor.id).po_count).to eq(4)
    end
  end

  describe "deleting" do
    let(:project) { create(:project) }
    let(:vendor) { described_class.create!(name: "Acme") }

    it "deletes a vendor that has no purchase orders" do
      expect(vendor.destroy).to be_truthy
      expect(described_class.exists?(vendor.id)).to be(false)
    end

    it "refuses to delete a vendor that purchase orders were raised against" do
      VendorManagement::PurchaseOrder.create!(project:, vendor:, total_value: 10)
      expect(vendor.destroy).to be(false)
      expect(described_class.exists?(vendor.id)).to be(true)
    end
  end
end
