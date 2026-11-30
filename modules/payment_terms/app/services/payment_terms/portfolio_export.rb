require "caxlsx"

module PaymentTerms
  # The Excel workbook behind the portfolio dashboard: the same rows the dashboard's numbers are summed from, with the
  # same filters, so the analysis can be checked or taken further in Excel.
  class PortfolioExport
    def initialize(query)
      @query = query
    end

    def call
      package = Axlsx::Package.new
      book = package.workbook
      header = book.styles.add_style(b: true, bg_color: "FFEFF2F6", border: { style: :thin, color: "FFBFC7D1" })
      money = book.styles.add_style(format_code: "#,##0")
      date = book.styles.add_style(format_code: "yyyy-mm-dd")
      month = book.styles.add_style(format_code: "mmm yyyy")
      percent = book.styles.add_style(format_code: "0%")

      totals = @query.call[:totals]
      book.add_worksheet(name: "Summary") do |sheet|
        sheet.add_row(["Portfolio summary (QAR)", @query.period_label], style: header)
        [
          ["Projects", totals[:projects]], ["Active", totals[:active]], ["Completed (not archived)", totals[:completed]],
          ["Archived (included)", totals[:archived]],
          ["New in the period", totals[:new_projects]], ["Completed in the period", totals[:finished_in_period]],
          ["Contract value", totals[:contract]], ["Invoiced", totals[:invoiced]], ["Collected", totals[:collected]],
          ["Waiting for payment", totals[:waiting]], ["Not yet invoiced", totals[:not_invoiced]],
          ["Overdue to invoice", totals[:overdue]], ["Vendor orders", totals[:po]]
        ].each { |label, value| sheet.add_row([label, value], style: [nil, value.is_a?(Float) ? money : nil]) }
        sheet.column_widths 30, 22
      end

      book.add_worksheet(name: "Projects") do |sheet|
        sheet.add_row(["Project", "Identifier", "Status", "Archived", "Department", "Client", "Country", "Start", "End", "Contract", "Invoiced",
                       "Collected", "Waiting for payment", "Not yet invoiced", "Vendor orders", "POs"], style: header)
        @query.project_rows.each do |r|
          sheet.add_row([r["project_name"], r["identifier"], r["status"], r["archived"] ? "Yes" : "No", r["department"], r["client"], r["country"],
                         r["start_on"]&.to_date, r["end_on"]&.to_date, r["contract_qar"].to_f, r["invoiced_qar"].to_f, r["collected_qar"].to_f,
                         r["invoiced_qar"].to_f - r["collected_qar"].to_f, r["contract_qar"].to_f - r["invoiced_qar"].to_f,
                         r["po_qar"].to_f, r["po_count"].to_i],
                        style: [nil, nil, nil, nil, nil, nil, nil, date, date, money, money, money, money, money, money, nil])
        end
        sheet.column_widths 36, 18, 14, 10, 18, 18, 16, 12, 12, 14, 14, 14, 18, 16, 14, 6
      end

      book.add_worksheet(name: "Project managers") do |sheet|
        sheet.add_row(["Project manager", "Projects", "Active", "Contract (QAR)", "Collected (QAR)", "Collected %"], style: header)
        @query.manager_export_rows.each do |r|
          sheet.add_row([r[:name], r[:projects], r[:active], r[:contract], r[:collected],
                         r[:contract].positive? ? (r[:collected] / r[:contract]).round(3) : 0],
                        style: [nil, nil, nil, money, money, percent])
        end
        sheet.column_widths 32, 10, 10, 16, 16, 12
      end

      book.add_worksheet(name: "Billing pipeline") do |sheet|
        sheet.add_row(["Project", "Expected invoice month", "Amount (QAR)", "Payments"], style: header)
        @query.pipeline_rows.each do |r|
          sheet.add_row([r["project_name"], r["month"].to_date, r["amount_qar"].to_f, r["payments"].to_i], style: [nil, month, money, nil])
        end
        sheet.column_widths 36, 22, 16, 10
      end

      book.add_worksheet(name: "Vendor orders") do |sheet|
        sheet.add_row(["Project", "Vendor", "POs", "Value (QAR)"], style: header)
        @query.vendor_rows.each do |r|
          sheet.add_row([r["project_name"], r["vendor_name"], r["po_count"].to_i, r["value_qar"].to_f], style: [nil, nil, nil, money])
        end
        sheet.column_widths 36, 40, 8, 16
      end

      book.add_worksheet(name: "Filters") do |sheet|
        sheet.add_row(%w[Filter Value], style: header)
        @query.filter_lines.each { |line| sheet.add_row(line) }
        sheet.column_widths 22, 60
      end

      package.to_stream.read
    end
  end
end
