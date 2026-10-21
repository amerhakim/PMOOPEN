require "spec_helper"

RSpec.describe Projects::NewClientOption do
  let!(:field) do
    create(:project_custom_field, :list, name: "Client", is_required: true, is_for_all: true, possible_values: %w[Alpha Gamma Zeta])
  end

  def values = field.reload.custom_options.order(:position).pluck(:value)

  it "adds a client that is not in the list, in alphabetical position, and returns it" do
    option = described_class.find_or_create("Beta Holdings")

    expect(option).to be_persisted
    expect(values).to eq(["Alpha", "Beta Holdings", "Gamma", "Zeta"])
    expect(field.custom_options.order(:position).pluck(:position)).to eq([1, 2, 3, 4])
  end

  it "puts a client that sorts last at the end and one that sorts first at the top" do
    described_class.find_or_create("Zulu")
    described_class.find_or_create("Aaa")

    expect(values).to eq(%w[Aaa Alpha Gamma Zeta Zulu])
  end

  it "returns the existing client for the same name in any letter case or with extra spaces" do
    existing = field.custom_options.find_by(value: "Gamma")

    expect(described_class.find_or_create("  gamma ")).to eq(existing)
    expect(described_class.find_or_create("GAMMA")).to eq(existing)
    expect(field.custom_options.count).to eq(3)
  end

  it "does nothing for a blank name" do
    expect(described_class.find_or_create("   ")).to be_nil
    expect(field.custom_options.count).to eq(3)
  end

  it "does nothing when there is no Client list field" do
    field.destroy

    expect(described_class.find_or_create("Beta")).to be_nil
  end

  it "ignores a Client field that is not a list" do
    field.destroy
    create(:project_custom_field, name: "Client", field_format: "string", is_for_all: true)

    expect(described_class.find_or_create("Beta")).to be_nil
  end
end
