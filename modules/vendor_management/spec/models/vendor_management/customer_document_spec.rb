require "spec_helper"

RSpec.describe VendorManagement::CustomerDocument do
  let(:project) { create(:project) }
  let(:user) { create(:user) }

  def upload(name, bytes, type = "application/octet-stream")
    file = Tempfile.new(["upload", File.extname(name)])
    file.binmode
    file.write(bytes)
    file.rewind
    ActionDispatch::Http::UploadedFile.new(tempfile: file, filename: name, type:)
  end

  def build_from(name, bytes, kind: "contract", reference: " C-12 ")
    described_class.from_upload(upload(name, bytes), project:, kind:, reference:, user:)
  end

  it "keeps a PDF contract with its type and a trimmed reference" do
    doc = build_from("contract.pdf", "%PDF-1.7 body")
    expect(doc).to be_valid
    expect(doc).to have_attributes(kind: "contract", reference: "C-12", filename: "contract.pdf", byte_size: 13)
  end

  it "accepts Word and Excel files by their signatures" do
    expect(build_from("c.docx", "PK\x03\x04 zip")).to be_valid
    expect(build_from("c.xls", "\xD0\xCF\x11\xE0 ole".b)).to be_valid
  end

  it "refuses a file whose content is not what its extension says" do
    expect(build_from("fake.pdf", "just text")).not_to be_valid
  end

  it "refuses an extension that is not allowed" do
    expect(build_from("run.exe", "MZ")).not_to be_valid
  end

  it "files an unknown type under other" do
    expect(build_from("a.pdf", "%PDF-1", kind: "whatever").kind).to eq("other")
  end

  it "never loads the bytes in a list" do
    build_from("a.pdf", "%PDF-1").save!
    expect(described_class.without_data.first.attributes).not_to have_key("data")
  end
end
