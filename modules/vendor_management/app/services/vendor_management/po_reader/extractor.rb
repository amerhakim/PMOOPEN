module VendorManagement
  module PoReader
    # OCR text of one QDS purchase order -> a structured PO hash. A CPU-only
    # 7B model is slow per token, so the work is split and kept small:
    #   - printed anchors ("Purchase Order No.", "Total Amount in USD ...")
    #     are read by HeaderHeuristics, no model needed;
    #   - call 1 reads only the non-table text and answers just the fields
    #     the anchors did not give (plus the payment schedule);
    #   - call 2 reads only the items table and answers compact rows.
    class Extractor
      HEADER_PROMPT = <<~PROMPT.freeze
        You read OCR text of a Purchase Order that Qatar Datamation Systems (QDS) issued to a supplier. The OCR is noisy.
        Answer ONLY with JSON containing exactly these keys (null when not printed): %<keys>s
        Rules:
        - Copy text as printed; never invent anything.
        - order_description: a short title (max 100 characters) of what is being bought.
        - installments: how the SUPPLIER is paid, from "Payment Terms". One entry per payment:
          {"description": "", "percent": null, "amount": null, "days_after_po": null}. Use percent for percentages ("10% On Signing" -> 10),
          amount for amounts, days_after_po for "N days". "60 Days Credit" -> one entry percent 100, days_after_po 60.
          "Annual Payment for 3 Years (QAR 1,000,000.17)" -> 3 entries with that amount each. No payment information -> [].
        TEXT:
        %<text>s
      PROMPT

      LINES_PROMPT = <<~PROMPT.freeze
        You read the OCR text of the items table of a Purchase Order. Cells are separated by " | ".
        Answer ONLY with JSON: {"rows": [["section", "part_no", "description", qty, unit_price, total], ...]}
        Rules:
        - One row per table row, in order, including rows under headings such as "Optional: ..." or "Shipping & Cargo Charges"
          (a heading is the section for the rows below it; use "" when there is none). Never skip a row.
        - Join a description (and a part number) that wraps onto several lines into one value.
        - Numbers are plain numbers without thousands separators. A row with "-" or no price has unit_price 0 and total 0.
        - If there is no items table but a service with a price is described (for example a proposal cost with discounts), return ONE row:
          description = the service title, qty 1, unit_price and total = the FINAL price to be paid.
        - Do not add totals, taxes or payment-term rows.
        TEXT:
        %<text>s
      PROMPT

      HEADER_KEYS = {
        "order_description" => '""', "special_note" => '""', "incoterm" => '""', "delivery_address" => '""',
        "end_user_name" => '""', "installments" => "[...]",
        "po_number" => '""', "issue_date_text" => '"as printed, e.g. 10-Sep-26"', "supplier_name" => '""',
        "quotation_ref" => '""', "currency" => '"QAR|USD|SAR|OMR"', "total_value" => "0", "payment_terms" => '"verbatim"'
      }.freeze
      ANCHORED = %w[po_number issue_date_text supplier_name quotation_ref currency total_value payment_terms].freeze

      TABLE_START = /part\s*no|description|s\.?\s*no\b.*\bqty|unit\s*price/i
      TABLE_END = /total\s+amount\s+in|amount\s+in\s+words|final\s+discounted|payment\s+terms/i
      MAX_TEXT = 6000
      BELOW_TABLE = /contact|regards|e-?mail|coordinator|signature|page\s+\d+\s+of|end[- ]user|p\.?o\.? box/i

      def initialize(text, client: nil, parsed_lines: [])
        @text = text.to_s
        @client = client
        @parsed_lines = Array(parsed_lines)
      end

      def call
        warnings = []
        anchors = HeaderHeuristics.new(@text).call
        # not the QDS template (supplier portals, distributor quotes): look for the labels such documents use
        @generic = anchors["po_number"].blank?
        anchors = anchors.merge(GenericHeader.new(@text).call) if @generic # the labels found win over the template guesses
        table_text, other_text = split_table(compact(@text))

        header = header_from_model(anchors, other_text, warnings)
        lines = choose_lines(anchors["total_value"], table_text, warnings)

        {
          "po_number" => anchors["po_number"] || header["po_number"],
          "issue_date_text" => anchors["issue_date_text"] || header["issue_date_text"],
          "supplier_name" => anchors["supplier_name"] || header["supplier_name"],
          "quotation_ref" => anchors["quotation_ref"] || header["quotation_ref"],
          "currency" => anchors["currency"] || header["currency"],
          "total_value" => @net_total || anchors["total_value"] || Numbers.money(header["total_value"]),
          "order_description" => anchors["order_description"].presence || header["order_description"].presence || describe(lines),
          "special_note" => anchors["special_note"] || header["special_note"],
          "payment_terms" => anchors["payment_terms"] || header["payment_terms"],
          "incoterm" => anchors["incoterm"] || header["incoterm"],
          "delivery_address" => header["delivery_address"],
          "end_user_name" => anchors["end_user_name"] || header["end_user_name"],
          "installments" => Array(anchors["installments"] || header["installments"]),
          "lines" => lines,
          "discount" => @discount.to_f.positive? ? @discount : nil,
          "warnings" => warnings
        }
      end

      private

      # Collapse the layout whitespace (it costs a lot of model tokens) into
      # " | " cell separators and drop empty lines and OCR debris.
      def compact(text)
        text.lines.filter_map do |line|
          cleaned = line.strip.gsub(/\s{2,}/, " | ").gsub(/(\| )+\|/, "|")
          next if cleaned.empty? || cleaned.length < 3 || cleaned.match?(/\A[\W_]+\z/)

          cleaned
        end
      end

      # => [table_text, everything_else_text]
      def split_table(lines)
        start = lines.index { |l| l.match?(TABLE_START) && l.count("|") >= 2 } || lines.index { |l| l.match?(TABLE_START) }
        return [lines.join("\n").truncate(MAX_TEXT), lines.join("\n").truncate(MAX_TEXT)] if start.nil?

        stop = lines[start..].index { |l| l.match?(TABLE_END) }
        stop = stop ? start + stop : lines.size - 1
        table = lines[start..stop]
        other = lines[0...start] + lines[(stop + 1)..].to_a
        [table.join("\n").truncate(MAX_TEXT), other.join("\n").truncate(MAX_TEXT)]
      end

      # The model is only asked for what the printed anchors did not give.
      # Simple payment terms ("60 Days Credit", "Annual payment for 3 years
      # (QAR ...)", percentages) are turned into a schedule by PaymentSchedule
      # without it.
      def header_from_model(anchors, other_text, warnings)
        # a document that is not on the QDS template rarely prints all of these; the reviewer fills the rest in
        # (waiting minutes for a slow model to guess them is not worth it)
        wanted = @generic ? %w[po_number] : %w[po_number issue_date_text supplier_name total_value currency]
        critical = wanted.reject { |k| anchors[k] }
        terms = anchors["payment_terms"].to_s
        simple_terms = anchors["installments"] || terms.match?(/\d+\s*days?/i) || terms.match?(/(annual|yearly)\D{0,40}\d+\s*years?/i) || terms.blank?
        return {} if critical.empty? && simple_terms

        needed = %w[order_description delivery_address] + critical + (simple_terms ? [] : %w[installments])
        needed += %w[quotation_ref payment_terms special_note incoterm end_user_name].reject { |k| anchors[k] }
        keys = "{#{needed.uniq.map { |k| "\"#{k}\": #{HEADER_KEYS[k]}" }.join(', ')}}"
        ask(HEADER_PROMPT, { keys:, text: other_text }, 700, warnings, "header")
      end

      # The table read from the scan's geometry is exact when it adds up to the
      # printed total; otherwise the model reads the items (and the closer of
      # the two wins).
      # Purchase orders here cannot hold a negative line, so a discount line printed in the
      # document is left out and reported (the lines were matched against the total with it in).
      def choose_lines(total, table_text, warnings)
        lines = choose_lines_with_discounts(total, table_text, warnings)
        discounts, kept = lines.partition { |l| l["line_total"].to_f.negative? || l["unit_price"].to_f.negative? }
        @discount = discounts.sum { |d| d["line_total"].to_f.abs }.round(2)
        if @discount.positive?
          warnings << "The document has a discount of #{format('%.2f',
                                                               @discount)}; it is entered in the Discount field, so the PO total matches the document."
        end
        kept
      end

      def choose_lines_with_discounts(total, table_text, warnings)
        @parsed_lines = tidy(@parsed_lines.reject { |l| summary_row?(l, total) })
        narrative = narrative_line(total, warnings)
        return narrative if narrative

        parsed_sum = @parsed_lines.sum { |l| l["line_total"].to_f }
        repaired_sum = @parsed_lines.sum { |l| line_value(l) }
        net = net_target(total)
        # "Special Discount ($15,000.00)" printed between the net total and the grand total: the items less that
        # discount are the grand total, so the discount goes in as a negative line (see choose_lines)
        discount = printed_discount
        if @parsed_lines.any? && total && discount && !close?(parsed_sum, total) && close?(parsed_sum - discount, total)
          return @parsed_lines + [{ "section" => nil, "part_no" => nil, "description" => "Discount (as printed in the document)",
                                    "quantity" => 1, "unit_price" => -discount, "line_total" => -discount }]
        end
        if @parsed_lines.any?
          sums = [parsed_sum, repaired_sum]
          if total.nil? || sums.any? { |x| close?(x, total) }
            return @parsed_lines
          end

          # The printed total includes VAT that is not part of the items: the PO is entered without it
          if net && sums.any? { |x| close?(x, net) }
            note_vat(total, net, warnings)
            return @parsed_lines
          end
        end
        # Quantities but no prices (a quote that only prints the grand total): keep the items,
        # and put the printed total on one extra line so the PO value is right.
        if @parsed_lines.size >= 2 && total && parsed_sum.zero?
          warnings << "The document shows quantities but no price per item; the items were entered with no price and one line carries the total."
          items = @parsed_lines.map { |l| l.merge("unit_price" => 0.0, "line_total" => 0.0) }
          return items + [{ "section" => nil, "part_no" => nil, "description" => "Total price of the items above (as printed in the document)",
                            "quantity" => 1, "unit_price" => total, "line_total" => total }]
        end
        # Misread digits are repaired by the Validator (and flagged). Rows that were read are worth
        # more to the reviewer than one line for the whole PO, so they are kept unless they are far off.
        target = net || total
        if @parsed_lines.size >= 2 && target && ([parsed_sum, repaired_sum].any? do |x|
          (x - target).abs <= target * 0.5
        end || sound_rows?(@parsed_lines))
          note_vat(total, net, warnings) if net
          warnings << "The table was read from the scan, but its amounts add up to #{format('%.2f',
                                                                                            repaired_sum)} and the document says #{format(
                                                                                              '%.2f', target
                                                                                            )}. Check the amounts below."
          return @parsed_lines
        end

        # The table could not be read as rows: the model reads the items when it is asked to (only the
        # background re-read does), otherwise one line carries the PO value for the reviewer to split.
        rows = ask(LINES_PROMPT, { text: table_text }, 2500, warnings, "items")
        from_model = dedupe(rows_to_lines(rows))
        return fallback_line(total, warnings) if from_model.empty?

        model_sum = from_model.sum { |l| l["line_total"].to_f }
        reference = net || total.to_f
        if @parsed_lines.empty? || (model_sum - reference).abs < (parsed_sum - reference).abs
          warnings << "The table read from the scan did not add up to the PO total, so the AI's reading of the items was used." if @parsed_lines.any?
          from_model
        else
          @parsed_lines
        end
      end

      # "Sub total", "15% VAT", "Total" rows under the items are not items
      def summary_row?(line, total)
        description = line["description"].to_s
        return true if line["quantity"].nil? && description.match?(/\A\W*(sub\s*-?\s*)?total\b|\bVAT\b|amount in words/i)

        printed = [total, subtotal_figure, vat_figures&.dig(:amount)].compact
        line["quantity"].nil? && line["unit_price"].to_f.zero? && printed.any? { |x| (line["line_total"].to_f - x).abs < 0.01 }
      end

      # Rows from a scan need a little tidying: text picked up below the table (no amounts at all),
      # a discount printed in brackets (the brackets are lost, so the amount looks positive), and a
      # quantity that was not read when the unit price and the total are the same.
      def tidy(lines)
        real = lines.reject do |l|
          l["quantity"].nil? && l["unit_price"].to_f.zero? && l["line_total"].to_f.zero? && l["description"].to_s.match?(BELOW_TABLE)
        end
        real = lines if real.empty?
        real.map do |l|
          l = l.dup
          if l["description"].to_s.match?(/\A\W*(one\s*time\s+)?discount/i) && l["line_total"].to_f.positive?
            l["unit_price"] = -l["unit_price"].to_f.abs if l["unit_price"]
            l["line_total"] = -l["line_total"].to_f.abs
          end
          l["quantity"] = 1 if l["quantity"].nil? && l["unit_price"] && l["unit_price"] == l["line_total"]
          l
        end
      end

      # rows whose own arithmetic holds (quantity x unit price = total) are a table that was read properly,
      # even if a few amounts or optional items make the sum differ from the printed total
      def sound_rows?(lines)
        return false if lines.size < 3

        priced = lines.select { |l| l["quantity"] && l["unit_price"].to_f.nonzero? }
        priced.size >= lines.size * 0.7 && priced.count do |l|
          ((l["quantity"].to_f * l["unit_price"].to_f) - l["line_total"].to_f).abs <= [l["line_total"].to_f.abs * 0.01,
                                                                                       0.05].max
        end >= priced.size * 0.7
      end

      def close?(sum, target)
        target && (sum - target).abs <= [target.abs * 0.005, 1.0].max
      end

      # a row's own arithmetic: quantity x unit price when both are known, else its printed total
      def line_value(line)
        qty = line["quantity"]
        unit = line["unit_price"]
        qty && unit && qty.to_f.positive? ? (qty.to_f * unit.to_f).round(2) : line["line_total"].to_f
      end

      # The amount the items should add up to when the printed total includes VAT:
      # the printed sub total, or the total less the printed VAT.
      def net_target(total)
        vat = vat_figures
        sub = subtotal_figure
        return nil unless vat
        return sub if sub && (total.nil? || total > sub) # the printed sub total is the amount before VAT
        return nil unless total && vat[:amount] < total

        (total - vat[:amount]).round(2)
      end

      def note_vat(total, net, warnings)
        @net_total = net
        vat = vat_figures
        total = (net + vat[:amount]).round(2) if total.nil? || !close?(net + vat[:amount], total)
        warnings << "The document total #{format('%.2f',
                                                 total)} includes VAT #{vat[:percent]}% (#{format('%.2f',
                                                                                                  vat[:amount])}); the purchase order is entered without VAT (#{format(
                                                                                                    '%.2f', net
                                                                                                  )})."
      end

      def printed_discount
        m = @text.match(/discount[^\d\n]{0,30}?\(?\s*[$€£]?\s*\(?([\d,]*\d\.\d{2})\)?/i)
        m && Numbers.money(m[1])
      end

      def subtotal_figure
        m = @text.match(/Sub\s*-?\s*total[^\d\n]{0,40}?([\d,]*\d\.\d{2})/i)
        m && Numbers.money(m[1])
      end

      # Service POs describe a price build-up (proposal cost, discounts, "Final
      # Discounted Price") instead of items. That is one line at the final price.
      def narrative_line(total, warnings)
        return nil unless total && @parsed_lines.size >= 2

        buildup = @parsed_lines.count { |l| l["description"].to_s.match?(/discount|revised|reduced|original|proposal/i) }
        return nil unless buildup >= 2

        title = @parsed_lines.first["section"].presence || "Services per the purchase order"
        steps = @parsed_lines.filter_map { |l| l["description"].presence }.join("; ")
        warnings << "The PO shows a price build-up (#{steps}); it was entered as one line at the final price."
        [{ "section" => nil, "part_no" => nil, "description" => title, "quantity" => 1, "unit_price" => total,
           "line_total" => total }]
      end

      # Nothing readable but the printed total: keep the PO's value with one
      # line the reviewer can rename or split.
      def fallback_line(total, warnings)
        return [] unless total

        warnings << "The items could not be read; one line was created for the PO total. Replace it with the real items."
        net = net_target(total)
        note_vat(total, net, warnings) if net
        value = net || total
        [{ "section" => nil, "part_no" => nil, "description" => @parsed_lines.first&.dig("section").presence || "As per the purchase order",
           "quantity" => 1, "unit_price" => value, "line_total" => value }]
      end

      # "15% VAT   64,500.00" / "VAT (15%)  64,500.00" printed under the items
      def vat_figures
        @vat_figures ||= begin
          m = @text.match(/(\d+(?:\.\d+)?)\s*%\s*VAT\D{0,25}?([\d,]*\d\.\d{2})/i) ||
              @text.match(/VAT\s*\(?\s*(\d+(?:\.\d+)?)\s*%\s*\)?\D{0,25}?([\d,]*\d\.\d{2})/i) ||
              @text.match(/\bVAT\b(?:\s+in\s+[A-Z]{3})?[^\d\n]{0,25}?()([\d,]*\d\.\d{2})/i)
          amount = m && Numbers.money(m[2])
          if amount&.positive?
            percent = m[1].presence || begin
              sub = subtotal_figure
              sub&.positive? ? (amount * 100 / sub).round : "15"
            end
            { percent: percent.to_s, amount: }
          else
            false
          end
        end
        @vat_figures || nil
      end

      def vat_line(vat)
        { "section" => nil, "part_no" => nil, "description" => "VAT #{vat[:percent]}%", "quantity" => 1,
          "unit_price" => vat[:amount], "line_total" => vat[:amount] }
      end

      def describe(lines)
        first = lines.first
        return nil unless first

        (first["section"].presence || first["description"]).to_s.truncate(100)
      end

      # The model sometimes repeats rows (once without and once with their
      # section heading). Same part number + prices (or same description +
      # total) = same row; keep the one that has a section.
      def dedupe(lines)
        kept = {}
        lines.each do |l|
          key = [l["part_no"].to_s.downcase.presence || l["description"].to_s.downcase.first(30), l["unit_price"],
                 l["line_total"]]
          if kept[key]
            kept[key] = l if kept[key]["section"].blank? && l["section"].present?
          else
            kept[key] = l
          end
        end
        kept.values
      end

      def ask(template, values, max_tokens, warnings, label)
        return {} if @client.nil? # the read does not wait for a model (see Pipeline)

        prompt = values.reduce(template) { |acc, (key, value)| acc.sub("%<#{key}>s") { value.to_s } }
        answer = @client.generate_json(prompt, max_tokens:)
        answer.is_a?(Hash) ? answer : {}
      rescue OllamaClient::Error => e
        warnings << "AI could not read the #{label}: #{e.message}"
        {}
      end

      def rows_to_lines(answer)
        Array(answer["rows"]).filter_map do |row|
          row = row.values if row.is_a?(Hash)
          next unless row.is_a?(Array) && row.size >= 3

          section, part_no, description, qty, unit, total = row.size >= 6 ? row[0, 6] : ["", nil, *row[0, 4]]
          {
            "section" => section.to_s.strip.presence,
            "part_no" => part_no.to_s.strip.presence,
            "description" => description.to_s.gsub(/\s+/, " ").strip,
            "quantity" => Numbers.parse(qty),
            "unit_price" => Numbers.money(unit),
            "line_total" => Numbers.money(total)
          }
        end.reject { |l| l["description"].blank? && l["line_total"].nil? }
      end
    end
  end
end
