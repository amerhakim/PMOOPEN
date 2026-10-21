require "roo"
require "caxlsx"

module PaymentTerms
  # Adds the contract lines and payments of one project from an Excel sheet (one row per payment). Everything is
  # checked first: when any row has a problem nothing is imported and every problem is listed with its row number, so
  # the sheet can be corrected and uploaded again. A row that is already in the project (same contract line, payment,
  # amount and expected invoice date) is skipped, so uploading the same sheet twice does not duplicate anything.
  class PaymentsImport
    Result = Struct.new(:lines_created, :payments_created, :skipped, :errors, keyword_init: true) do
      def success? = errors.empty?
    end

    COLUMNS = [
      "Contract line", "Line value", "Currency", "Payment", "Percent", "Amount", "Expected invoice date", "Invoiced",
      "Invoice number", "Invoice date", "Expected collection date", "Collected", "Collection date", "Comments"
    ].freeze

    YES = %w[yes y true 1 x نعم].freeze
    DATE_FORMATS = %w[%d/%m/%Y %d-%m-%Y %Y-%m-%d %d.%m.%Y %d/%b/%Y %d-%b-%Y %d-%b-%y %d/%m/%y].freeze

    # The sheet to download: the real headers, three example rows, and a second tab that says how to fill it.
    def self.sample_xlsx
      package = Axlsx::Package.new
      package.workbook.add_worksheet(name: "Payments") do |sheet|
        sheet.add_row(COLUMNS)
        sheet.add_row(["Implementation", 1_000_000, "QAR", "Advance payment", 30, nil, "15/11/2026", "Yes", "INV-001",
                       "15/11/2026", "15/12/2026", "No", nil, nil])
        sheet.add_row(["Implementation", nil, nil, "On delivery", 50, nil, "15/02/2027", "No", nil, nil, nil, "No", nil, nil])
        sheet.add_row(["Support year 1", 200_000, "QAR", "Annual support", nil, 200_000, "01/01/2027", "No", nil, nil, nil, "No",
                       nil, "Paid yearly"])
      end
      package.workbook.add_worksheet(name: "How to fill") do |sheet|
        [
          "One row per payment. Keep the headers of the first sheet as they are.",
          "Contract line: the name of the line (for example Implementation). New names are created, existing names are added to.",
          "Line value and Currency (QAR or SAR): write them on the first row of a new contract line.",
          "Payment: the name of the payment. Required.",
          "Percent or Amount: fill one of them (the other is worked out from the line value).",
          "Dates: day/month/year, for example 15/11/2026.",
          "Invoiced and Collected: Yes or No. Empty means No."
        ].each { |line| sheet.add_row([line]) }
      end
      package.to_stream.read
    end

    def initialize(project, file_path)
      @project = project
      @file_path = file_path
    end

    def call
      rows = read_rows_or_failure
      return rows if rows.is_a?(Result)

      errors = []
      plan = rows.filter_map { |row| plan_row(row, errors) }
      return Result.new(lines_created: 0, payments_created: 0, skipped: 0, errors:) if errors.any?
      if plan.empty?
        return Result.new(lines_created: 0, payments_created: 0, skipped: 0,
                          errors: ["The sheet has no payment rows."])
      end

      save(plan)
    end

    Row = Struct.new(:number, :cells, :percent_cell, keyword_init: true)

    private

    def read_rows_or_failure
      read_rows
    rescue StandardError => e
      Result.new(lines_created: 0, payments_created: 0, skipped: 0,
                 errors: ["This file could not be read as an Excel (.xlsx) sheet: #{e.message}"])
    end

    def read_rows
      sheet = Roo::Spreadsheet.open(@file_path, extension: :xlsx).sheet(0)
      return [] if sheet.last_row.nil?

      (2..sheet.last_row).filter_map do |number|
        cells = sheet.row(number)
        next if cells.compact.all? { |c| c.to_s.strip.empty? }

        Row.new(number:, cells:, percent_cell: sheet.celltype(number, 5) == :percentage)
      end
    end

    # => a hash describing what to create for the row, or nil (and a message in errors)
    def plan_row(row, errors)
      name, line_value, currency, description, percent, amount, expected_invoice, invoiced, invoice_no, invoice_date, expected_collection, collected, collection_date, comments = row.cells
      problems = []
      problems << "Contract line is missing" if name.to_s.strip.empty?
      problems << "Payment is missing" if description.to_s.strip.empty?

      percent = parse_percent(percent, row.percent_cell)
      amount = parse_number(amount)
      line_value = parse_number(line_value)
      problems << "Percent is not a number" if percent == :invalid
      problems << "Amount is not a number" if amount == :invalid
      problems << "Line value is not a number" if line_value == :invalid
      problems << "Percent or Amount is needed" if [percent, amount].all?(&:nil?)
      currency = currency.to_s.strip.upcase.presence
      problems << "Currency must be #{PaymentTerms::ContractLine::CURRENCIES.join(' or ')}" if currency && !PaymentTerms::ContractLine::CURRENCIES.include?(currency)

      dates = { expected_invoice_date: expected_invoice, invoice_date:, expected_collection_date: expected_collection,
                actual_collection_date: collection_date }
                .transform_values do |v|
        parse_date(v)
      end
      dates.each { |field, v| problems << "#{field.to_s.humanize} is not a date" if v == :invalid }

      if problems.any?
        errors << "Row #{row.number}: #{problems.join('; ')}."
        return nil
      end

      {
        row: row.number, line: name.to_s.squish, line_value:, currency:, description: description.to_s.squish, percent:, amount:,
        invoiced: yes?(invoiced), invoice_number: invoice_no.to_s.strip.presence, collected: yes?(collected), comments: comments.to_s.strip.presence, **dates
      }
    end

    def save(plan)
      lines_created = payments_created = skipped = 0
      errors = []

      ActiveRecord::Base.transaction do
        lines = {}
        plan.each do |item|
          key = item[:line].downcase
          lines[key] ||= find_or_build_line(item).tap { |line| lines_created += 1 if line.new_record? }
          line = lines[key]
          line.save! if line.new_record?

          payment = build_payment(line, item)
          if duplicate?(line, payment)
            skipped += 1
          elsif payment.save
            payments_created += 1
          else
            errors << "Row #{item[:row]}: #{payment.errors.full_messages.to_sentence}."
          end
        end
        raise ActiveRecord::Rollback if errors.any?
      end

      return Result.new(lines_created: 0, payments_created: 0, skipped: 0, errors:) if errors.any?

      Result.new(lines_created:, payments_created:, skipped:, errors: [])
    end

    def find_or_build_line(item)
      PaymentTerms::ContractLine.where(project: @project).where("LOWER(name) = ?", item[:line].downcase).first ||
        PaymentTerms::ContractLine.new(project: @project, name: item[:line], component_value: item[:line_value],
                                       currency: item[:currency] || "QAR")
    end

    def build_payment(line, item)
      payment = line.payments.new(
        description: item[:description], expected_invoice_date: item[:expected_invoice_date], invoiced: item[:invoiced],
        invoice_number: item[:invoice_number], invoice_date: item[:invoice_date], expected_collection_date: item[:expected_collection_date],
        collected: item[:collected], actual_collection_date: item[:actual_collection_date], comments: item[:comments]
      )
      if item[:percent]
        payment.percent = item[:percent]
      else
        payment.value = item[:amount]
        payment.entered_field = "value"
      end
      payment
    end

    def duplicate?(line, payment)
      return false if line.new_record?

      existing = line.payments.where("LOWER(description) = ?", payment.description.downcase)
                     .where(expected_invoice_date: payment.expected_invoice_date)
      existing = payment.percent ? existing.where(percent: payment.percent) : existing.where(value: payment.value)
      existing.exists?
    end

    def yes?(value)
      value == true || YES.include?(value.to_s.strip.downcase)
    end

    # 30, "30", "30 %", and a percent-formatted cell (which Excel stores as 0.3)
    def parse_percent(value, percent_cell)
      return nil if value.nil? || value.to_s.strip.empty?

      number = parse_number(value)
      return number if number.nil? || number == :invalid

      percent_cell ? (number * 100).round(2) : number
    end

    def parse_number(value)
      return nil if value.nil? || value.to_s.strip.empty?
      return value.to_f if value.is_a?(Numeric)

      cleaned = value.to_s.strip.delete("%").delete(",").delete(" ")
      Float(cleaned)
    rescue ArgumentError
      :invalid
    end

    def parse_date(value)
      return nil if value.nil? || value.to_s.strip.empty?
      return value.to_date if value.respond_to?(:to_date) && !value.is_a?(String)

      text = value.to_s.strip
      DATE_FORMATS.each do |format|
        return Date.strptime(text, format)
      rescue ArgumentError
        next
      end
      :invalid
    end
  end
end
