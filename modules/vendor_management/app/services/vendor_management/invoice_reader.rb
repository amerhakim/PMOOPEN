require "open3"
require "tempfile"
require "timeout"

module VendorManagement
  # Reads a vendor's invoice (PDF or a picture of it) and suggests what to type: the invoice number, its dates and
  # amount, and which purchase order of the project it belongs to. Nothing is saved: the person checks the
  # suggestion and presses "Add invoice". No model is used (the same OCR as the PO reader), so a scan is read in seconds.
  class InvoiceReader
    class Error < StandardError; end

    Result = Struct.new(:invoice_no, :invoice_date, :due_date, :amount, :currency, :po_id, :po_reason, :candidates, :warnings,
                        :text_length, keyword_init: true)

    PICTURES = %w[.png .jpg .jpeg .tif .tiff .gif .webp].freeze
    DATE = %r{(\d{1,2}[-/. ](?:\d{1,2}|[A-Za-z]{3,9})[-/. ,]+\d{2,4}|\d{4}[-/]\d{1,2}[-/]\d{1,2}|[A-Za-z]{3,9}\.? \d{1,2},? \d{4})}
    AMOUNT = /(\d{1,3}(?:[,\s]\d{3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)/
    GRAND = /grand\s+total|total\s+amount\s+due|amount\s+due|balance\s+due|total\s+payable|net\s+payable|total\s+(?:amount\s+)?(?:incl|including|with)\w*\.?\s*(?:of\s+)?vat|invoice\s+total|total\s+invoice\s+amount/i

    def self.call(bytes, filename:, purchase_orders:)
      new(bytes, filename:, purchase_orders:).call
    end

    # the part that needs no OCR (and is easy to test): text -> suggestion
    def self.parse(text, filename:, purchase_orders:)
      new(nil, filename:, purchase_orders:).parse(text)
    end

    def initialize(bytes, filename:, purchase_orders:)
      @bytes = bytes
      @filename = filename.to_s
      @purchase_orders = purchase_orders.to_a
    end

    def call
      parse(read_text)
    end

    def parse(text)
      text = text.to_s
      warnings = []
      amount = find_amount(text)
      po_id, reason, candidates = match_purchase_order(text, amount)
      number = find_number(text)
      warnings << :no_number if number.blank?
      warnings << :no_amount if amount.nil?
      warnings << :no_po if po_id.nil?
      warnings << :little_text if text.strip.length < 60
      Result.new(invoice_no: number, invoice_date: find_date(text, /invoice\s+date|date\s+of\s+invoice|tax\s+point|issue\s+date|\bdate\b/i),
                 due_date: find_date(text, /due\s+date|payment\s+due|due\s+on|pay(?:able)?\s+by|due\s+by/i), amount:, currency: find_currency(text),
                 po_id:, po_reason: reason, candidates:, warnings:, text_length: text.length)
    end

    private

    def read_text
      raise Error, "empty" if @bytes.blank?

      ext = File.extname(@filename).downcase
      if ext == ".pdf"
        PoReader::PdfOcr.new(@bytes).call.text
      elsif PICTURES.include?(ext)
        ocr_picture(ext)
      else
        raise Error, "unsupported"
      end
    rescue PoReader::PdfOcr::Error => e
      raise Error, e.message
    end

    def ocr_picture(ext)
      Tempfile.create(["inv", ext]) do |file|
        file.binmode
        file.write(@bytes)
        file.flush
        out, err, status = Timeout.timeout(90) do
          Open3.capture3("tesseract", file.path, "stdout", "--psm", "4", "--dpi", "300", "-l", "eng", "-c",
                         "preserve_interword_spaces=1")
        end
        raise Error, err.to_s[0, 200] unless status.success?

        out
      end
    end

    NUMBER_LABEL = /(?:tax\s+)?invoice\s*(?:no\.?|number|num\.?|#|ref(?:erence)?)\s*[:#-]?\s*([A-Za-z0-9][A-Za-z0-9\-\/._]{2,30})/i
    NOT_A_NUMBER = /\A(?:date|due|total|amount|issued?|from|to|for|page|no|number)\z/i

    def find_number(text)
      text.scan(NUMBER_LABEL).flatten.each do |candidate|
        candidate = candidate.sub(/[.\-\/_]+\z/, "")
        return candidate unless candidate.match?(NOT_A_NUMBER) || candidate.length < 3
      end
      from_name = @filename[/inv(?:oice)?[\s_\-#.]*(?:no\.?[\s_\-#.]*)?0*(\d{2,})/i, 0]
      from_name&.strip&.delete_suffix(File.extname(from_name))
    end

    def find_date(text, label)
      text.each_line do |line|
        next unless (m = line.match(label))

        tail = line[m.end(0)..].to_s
        found = tail.match(DATE) or next
        date = to_date(found[1])
        return date if date
      end
      nil
    end

    # day first (12/10/2026 is 12 October); a four-digit year is read as it is
    def to_date(raw)
      s = raw.to_s.strip.gsub(/[,\s]+/, " ")
      return PoReader::Numbers.date(s) unless s.match?(/\d{4}/)

      ["%d-%b-%Y", "%d/%b/%Y", "%d %b %Y", "%d-%m-%Y", "%d/%m/%Y", "%d.%m.%Y", "%d %m %Y", "%Y-%m-%d", "%Y/%m/%d", "%b %d %Y",
       "%B %d %Y", "%d %B %Y", "%d-%B-%Y"].each do |format|
        return Date.strptime(s, format)
      rescue ArgumentError
        next
      end
      nil
    end

    def find_amount(text)
      lines = text.lines
      pick = lambda do |regex|
        lines.flat_map do |line|
          next [] unless (m = line.match(regex))

          line[m.end(0)..].to_s.scan(AMOUNT).flatten.filter_map { |n| PoReader::Numbers.money(n) }.select(&:positive?)
        end
      end
      grand = pick.call(GRAND)
      return grand.max if grand.any?

      totals = lines.reject { |l| l.match?(/sub\s*-?\s*total|total\s+vat|total\s+tax|vat\s+total/i) }
                    .flat_map { |l| l.match?(/\btotal\b/i) ? l.sub(/.*\btotal\b/i, "").scan(AMOUNT).flatten.filter_map { |n| PoReader::Numbers.money(n) }.select(&:positive?) : [] }
      totals.max
    end

    def find_currency(text)
      codes = text.scan(/\b(QAR|USD|SAR|OMR|AED|EUR|GBP)\b/i).flatten.map(&:upcase).tally
      return codes.max_by { |_, n| n }.first if codes.any?

      return "SAR" if text.match?(/\bSR\b/)
      return "QAR" if text.match?(/\bQR\b/)

      nil
    end

    # => [po id or nil, why, [[id, label, why], ...]]
    def match_purchase_order(text, amount)
      squashed = squash(text)
      exact = @purchase_orders.select do |po|
        (sq = squash(po.po_number)).length >= 5 && squashed.match?(/#{Regexp.escape(sq)}(?!\d)/)
      end
      exact = exact.reject { |po| exact.any? { |o| o != po && squash(o.po_number).include?(squash(po.po_number)) } }
      return [exact.first.id, :po_number, candidate_list(exact, :po_number)] if exact.size == 1

      by_vendor = @purchase_orders.select { |po| po.vendor && vendor_in_text?(po.vendor.name, text) }
      by_amount = by_vendor.select { |po| amount && po.po_installments.any? { |i| (i.amount.to_f - amount).abs < 0.5 } }
      return [by_amount.first.id, :installment_amount, candidate_list(by_vendor, :vendor)] if by_amount.size == 1
      return [by_vendor.first.id, :only_po_of_vendor, candidate_list(by_vendor, :vendor)] if by_vendor.size == 1

      [nil, nil, candidate_list(exact.presence || by_vendor, exact.any? ? :po_number : :vendor)]
    end

    def candidate_list(pos, why)
      pos.first(6).map { |po| [po.id, "#{po.po_number} · #{po.vendor&.name}", why] }
    end

    def squash(value)
      value.to_s.downcase.gsub(/[^a-z0-9]/, "")
    end

    def vendor_in_text?(name, text)
      tokens = PoReader::VendorMatcher.new([]).tokens(name)
      return false if tokens.empty?

      haystack = text.downcase.gsub(/[^a-z0-9\s]/, " ")
      tokens.count { |t| haystack.match?(/\b#{Regexp.escape(t)}\b/) } >= [tokens.size, 2].min && tokens.size.positive?
    end
  end
end
