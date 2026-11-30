require "caxlsx"

module PaymentTerms
  # The High-Level Status report as the PMO sheet it replaces: the same columns, in the same order.
  class HighLevelStatusExport
    COLUMNS = ["S/N", "O&D", "Project Manager", "Country", "Customer Name", "Project Name", "Current Phase", "Start Month",
               "Expected Completion Month", "Project Value (QAR)", "Remarks / Overall Progress"].freeze
    WIDTHS = [6, 12, 24, 16, 30, 44, 16, 14, 16, 18, 70].freeze

    def initialize(rows) = @rows = rows

    def call
      package = Axlsx::Package.new
      package.workbook.add_worksheet(name: "High-Level Status") do |sheet|
        header = sheet.styles.add_style(b: true, bg_color: "FFE8EEF4", border: { style: :thin, color: "FFBFC7D1" },
                                        alignment: { wrap_text: true, vertical: :center })
        month = sheet.styles.add_style(format_code: "mmm yyyy", alignment: { vertical: :top })
        money = sheet.styles.add_style(format_code: "#,##0", alignment: { vertical: :top })
        text = sheet.styles.add_style(alignment: { vertical: :top })
        wrap = sheet.styles.add_style(alignment: { wrap_text: true, vertical: :top })
        sheet.add_row(COLUMNS, style: header)
        @rows.each_with_index do |r, i|
          sheet.add_row([i + 1, r.o_and_d, r.managers, r.country, r.client, r.project_name, label(r), r.start_on, r.end_on, r.value_qar, r.description],
                        style: [text, text, text, text, text, text, text, month, month, money, wrap],
                        types: [nil, nil, nil, nil, nil, nil, nil, :date, :date, nil, nil])
        end
        sheet.column_widths(*WIDTHS)
        sheet.auto_filter = "A1:K#{@rows.size + 1}"
        sheet.sheet_view.pane do |pane|
          pane.state = :frozen
          pane.y_split = 1
          pane.top_left_cell = "A2"
        end
      end
      package.to_stream.read
    end

    private

    def label(row)
      key = row.status
      key = nil if key == "no_status"
      key ? I18n.t("activerecord.attributes.project.status_codes.#{key}") : I18n.t("js.grid.widgets.project_status.not_set")
    end
  end
end
