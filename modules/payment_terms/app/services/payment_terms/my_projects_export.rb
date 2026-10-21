require "caxlsx"

module PaymentTerms
  # Mirrors the on-screen /my/payment_terms report -- same columns, same project grouping, and the project's own
  # columns (S/N, Project, O&D, Account Manager, Project Manager) are merged down all of that project's payment rows,
  # the way the page shows them. The controller decides which payments go in (the page's filters, or everything).
  class MyProjectsExport
    COLUMNS = [
      "S/N", "Project", "O&D", "Account Manager", "Project Manager",
      "Payment Terms", "Value", "Currency", "Invoiced", "Expected Invoice Date",
      "Collected", "Expected Collection Date", "Actual Collection Date", "Invoice Number", "Invoice Date", "Cancelled", "Comments"
    ].freeze
    MERGED_COLUMNS = 5 # S/N .. Project Manager
    WIDTHS = [6, 34, 12, 20, 20, 48, 14, 10, 10, 14, 10, 14, 14, 18, 14, 10, 40].freeze
    BORDER = { style: :thin, color: "FFBFC7D1" }.freeze

    def initialize(payments_by_project:, o_and_ds:, account_managers:, project_managers:)
      @payments_by_project = payments_by_project
      @o_and_ds = o_and_ds
      @account_managers = account_managers
      @project_managers = project_managers
    end

    def call
      package = Axlsx::Package.new
      package.workbook.add_worksheet(name: "Invoicing") do |sheet|
        styles = build_styles(sheet)
        sheet.add_row(COLUMNS, style: styles[:header])

        @payments_by_project.each_with_index do |(project, payments), index|
          first_row = sheet.rows.size + 1
          payments.each do |payment|
            sheet.add_row(
              project_cells(project, index) + payment_cells(payment),
              style: Array.new(MERGED_COLUMNS, styles[:merged]) + payment_styles(styles),
              types: [nil, nil, nil, nil, nil, nil, nil, nil, nil, :date, nil, :date, :date, nil, :date, nil, nil]
            )
          end
          last_row = sheet.rows.size
          next unless last_row > first_row

          ("A".."E").each { |col| sheet.merge_cells("#{col}#{first_row}:#{col}#{last_row}") }
        end

        sheet.column_widths(*WIDTHS)
        sheet.sheet_view.pane do |pane|
          pane.state = :frozen
          pane.y_split = 1
          pane.top_left_cell = "A2"
        end
      end

      package.to_stream.read
    end

    private

    def project_cells(project, index)
      [index + 1, project.name, @o_and_ds[project.id], @account_managers[project.id],
       Array(@project_managers[project.id]).join(", ")]
    end

    def payment_cells(payment)
      [
        payment.description, payment.value, payment.currency, payment.invoiced? ? "Yes" : "No", payment.expected_invoice_date,
        payment.collected? ? "Yes" : "No", payment.expected_collection_date, payment.actual_collection_date, payment.invoice_number,
        payment.invoice_date, payment.cancelled? ? "Yes" : "No", payment.comments
      ]
    end

    # Payment Terms, Value, Currency, Invoiced, Expected Invoice Date, Collected, Expected Collection Date,
    # Actual Collection Date, Invoice Number, Invoice Date, Cancelled, Comments
    def payment_styles(styles)
      [styles[:text], styles[:money], styles[:text], styles[:text], styles[:date], styles[:text], styles[:date], styles[:date], styles[:text],
       styles[:date], styles[:text], styles[:text]]
    end

    def build_styles(sheet)
      add = ->(opts) { sheet.styles.add_style({ border: BORDER, alignment: { vertical: :center, wrap_text: true } }.merge(opts)) }
      {
        header: sheet.styles.add_style(b: true, bg_color: "FF1F4E79", fg_color: "FFFFFFFF", border: BORDER,
                                       alignment: { horizontal: :center, vertical: :center, wrap_text: true }),
        merged: add.call(alignment: { horizontal: :left, vertical: :center, wrap_text: true }),
        text: add.call({}),
        money: add.call(format_code: "#,##0.00"),
        date: add.call(format_code: "dd/mm/yyyy", alignment: { horizontal: :left, vertical: :center })
      }
    end
  end
end
