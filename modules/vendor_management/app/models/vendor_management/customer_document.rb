module VendorManagement
  # A file a project keeps from its customer: the contract, the customer's LPO, the financial or technical proposal,
  # or something else that belongs with them. The file itself lives in the `data` column; lists load rows with `without_data` so they never pull the bytes.
  class CustomerDocument < ApplicationRecord
    self.table_name = "vendor_management_customer_documents"

    KINDS = %w[contract lpo financial_proposal technical_proposal other].freeze
    ALLOWED_EXTENSIONS = %w[.pdf .doc .docx .xls .xlsx .png .jpg .jpeg .gif .webp .tif .tiff].freeze
    MAX_SIZE = 25.megabytes
    OLE = "\xD0\xCF\x11\xE0".b
    SIGNATURES = {
      ".pdf" => ["%PDF"], ".png" => ["\x89PNG".b], ".jpg" => ["\xFF\xD8".b], ".jpeg" => ["\xFF\xD8".b],
      ".gif" => ["GIF8"], ".webp" => ["RIFF"], ".tif" => ["II*\0".b, "MM\0*".b], ".tiff" => ["II*\0".b, "MM\0*".b],
      ".docx" => ["PK\x03\x04".b], ".xlsx" => ["PK\x03\x04".b], ".doc" => [OLE], ".xls" => [OLE]
    }.freeze

    belongs_to :project
    belongs_to :uploaded_by, class_name: "User"

    validates :kind, inclusion: { in: KINDS }
    validates :filename, presence: true
    validates :byte_size, numericality: { greater_than: 0, less_than_or_equal_to: MAX_SIZE }
    validate :allowed_file

    scope :without_data, -> { select(column_names - ["data"]) }

    def self.from_upload(uploaded, project:, kind:, reference:, user:)
      bytes = uploaded.read
      new(project:, kind: KINDS.include?(kind) ? kind : "other", reference: reference.to_s.strip.presence, uploaded_by: user,
          filename: File.basename(uploaded.original_filename.to_s), content_type: uploaded.content_type,
          byte_size: bytes.bytesize, data: bytes)
    end

    def extension
      File.extname(filename.to_s).downcase
    end

    private

    def allowed_file
      return if filename.blank?

      unless ALLOWED_EXTENSIONS.include?(extension)
        errors.add(:filename, :invalid)
        return
      end
      return if data.blank?

      head = data.byteslice(0, 8).to_s.b
      ok = SIGNATURES.fetch(extension, []).any? { |sig| head.start_with?(sig.b) }
      errors.add(:base, "#{filename} does not look like a #{extension.delete('.').upcase} file.") unless ok
    end
  end
end
