module PaymentTermsHelper
  PROJECT_STATUS_KEYS = %w[finished on_track at_risk off_track not_started on_hold discontinued no_status].freeze
  PROJECT_STATUS_COLOURS = {
    "finished" => %w[#dbeafe #1e40af], "on_track" => %w[#dcfce7 #166534], "at_risk" => %w[#fef3c7 #92400e],
    "off_track" => %w[#fee2e2 #991b1b], "not_started" => %w[#e5e7eb #374151], "discontinued" => %w[#e5e7eb #4b5563],
    "on_hold" => %w[#ede9fe #5b21b6], "no_status" => %w[#f3f4f6 #6b7280]
  }.freeze

  # The name the project status is shown under (the same words as everywhere else: Finished reads Completed)
  def payment_terms_project_status_label(key)
    return I18n.t("js.grid.widgets.project_status.not_set") if key.blank? || key == "no_status"

    I18n.t("activerecord.attributes.project.status_codes.#{key}")
  end

  # The column-filter row every list of this app shares (the one of the Project invoices list): a grey row under the column
  # headings with one input per column and the filter button in its first cell. These helpers draw its cells, so a list only
  # says which columns it can be filtered by. The inputs are named q[<name>] and sit inside a GET form around the table.
  LIST_FILTER_CELL = "background-color: var(--bgColor-muted, #f6f8fa); border-bottom: 1px solid var(--borderColor-default, #d0d7de); " \
                     "padding: 4px 6px; vertical-align: middle;".freeze
  LIST_FILTER_INPUT = "width:100%; height:28px; font-size:12px; border:1px solid var(--borderColor-default, #d0d7de); " \
                      "border-radius:6px; padding:0 6px; box-sizing:border-box;".freeze

  def list_filter_cell(content) = content_tag(:td, content, class: "payment-terms--filter-cell", style: LIST_FILTER_CELL)

  def list_filter_empty_cell = list_filter_cell("")

  def list_filter_apply_cell(label)
    button = render(Primer::Beta::Button.new(type: :submit, scheme: :primary, size: :small, "aria-label": label)) do
      render(Primer::Beta::Octicon.new(icon: :filter, size: :small))
    end
    list_filter_cell(button)
  end

  def list_filter_text(name, value, label)
    list_filter_cell(tag.input(type: "text", name: "q[#{name}]", value:, placeholder: label, "aria-label": label,
                               class: "payment-terms--filter-input", style: LIST_FILTER_INPUT))
  end

  def list_filter_month(name, value, label)
    list_filter_cell(tag.input(type: "month", name: "q[#{name}]", value:, "aria-label": label, class: "payment-terms--filter-input",
                               style: LIST_FILTER_INPUT))
  end

  def list_filter_select(name, options, selected, label)
    select = content_tag(:select, options_for_select([[t("payment_terms.filters.all"), ""]] + options, selected), name: "q[#{name}]",
                                                                                                                    class: "payment-terms--filter-select", "aria-label": label, style: LIST_FILTER_INPUT)
    list_filter_cell(select)
  end

  # Several values at once: a drop-down with a check box for each value, named q[<name>][], and an "All" box on top that ticks
  # or clears every value (it is not sent). `selected` is the list of chosen values; none chosen means no filter.
  def list_filter_multiselect(name, options, selected, label)
    chosen = Array(selected).map(&:to_s)
    everything = options.any? && options.all? { |_, value| chosen.include?(value.to_s) }
    summary_text =
      if chosen.empty? || everything then t("payment_terms.filters.all")
      elsif chosen.size == 1 then options.find { |_, value| value.to_s == chosen.first }&.first || chosen.first
      else t("payment_terms.filters.n_selected", count: chosen.size)
      end
    row_style = "display:flex; align-items:center; gap:6px; padding:3px 4px; font-size:12px; white-space:nowrap; cursor:pointer;"
    all_box = content_tag(:label, style: "#{row_style} font-weight:600; border-bottom:1px solid var(--borderColor-default, #d0d7de); margin-bottom:2px;") do
      tag.input(type: "checkbox", checked: everything, data: { select_all: true }) + t("payment_terms.filters.all")
    end
    items = options.map do |text, value|
      content_tag(:label, style: row_style) do
        tag.input(type: "checkbox", name: "q[#{name}][]", value:, checked: chosen.include?(value.to_s)) + text
      end
    end
    panel = content_tag(:div, all_box + safe_join(items),
                        style: "position:absolute; z-index:30; top:30px; left:0; min-width:100%; max-height:300px; overflow:auto; padding:6px 8px; " \
                               "background:var(--bgColor-default, #fff); border:1px solid var(--borderColor-default, #d0d7de); border-radius:6px; " \
                               "box-shadow:0 4px 12px rgba(31,35,40,.15);")
    summary = content_tag(:summary, summary_text, "aria-label": label,
                                                  style: "list-style:none; cursor:pointer; height:28px; line-height:26px; font-size:12px; padding:0 8px; " \
                                                         "border:1px solid var(--borderColor-default, #d0d7de); border-radius:6px; overflow:hidden; text-overflow:ellipsis; white-space:nowrap;")
    list_filter_cell(content_tag(:details, summary + panel, class: "payment-terms--filter-multi", style: "position:relative;"))
  end

  # A small pill with the project's status, for the narrow Status column
  def payment_terms_project_status_pill(project_or_key)
    key = project_or_key.respond_to?(:status_code) ? (project_or_key.status_code || "no_status") : project_or_key
    background, foreground = PROJECT_STATUS_COLOURS.fetch(key.to_s, PROJECT_STATUS_COLOURS["no_status"])
    content_tag(:span, payment_terms_project_status_label(key),
                style: "display:inline-block;padding:1px 7px;border-radius:10px;font-size:11px;line-height:1.5;background:#{background};color:#{foreground};")
  end

  # Account Manager is its own project attribute (client-relationship
  # owner), deliberately separate from whoever holds the Project Manager
  # role -- see db/migrate/20260908090000_create_account_manager_project_custom_field.rb.
  def payment_terms_account_manager(project)
    field = ProjectCustomField.find_by(name: "Account Manager")
    return nil unless field

    project.custom_value_for(field)&.value
  end

  # Whoever holds the "Project Manager" role on this project (via a real
  # membership, not a project attribute) -- joins names with ", " on the
  # rare case a project has more than one.
  def payment_terms_project_manager(project)
    names = project.memberships
                    .joins(:roles)
                    .where(roles: { name: "Project Manager" })
                    .distinct
                    .map { |member| member.principal.name }

    names.join(", ").presence
  end

  # Green once collected, red once invoiced but still not collected,
  # left at the default text color while neither has happened yet. Uses
  # Primer's own color-fg-success/color-fg-danger utility classes (same
  # tokens Primer::Beta::Text's color: :success/:danger map to) rather
  # than hardcoded hex, so this adapts correctly under dark mode / high
  # contrast themes instead of a fixed color.
  def payment_row_color_class(payment)
    if payment.cancelled?
      "color-fg-muted"
    elsif payment.collected?
      "color-fg-success"
    elsif payment.invoiced?
      "color-fg-danger"
    else
      ""
    end
  end

  # Full "QAR 1.23M"/"QAR 456K" label used on the analytics dashboard's KPI
  # cards and legends -- always at least a whole QAR figure, never raw
  # cents, so it stays readable next to a dozen other numbers on the page.
  def payment_terms_compact_currency(value, currency = @analytics_unit || @analytics_currency || "QAR")
    v = value.to_f
    return "#{currency} #{format('%.2f', v / 1_000_000)}M" if v.abs >= 1_000_000
    return "#{currency} #{(v / 1_000).round}K" if v.abs >= 1_000

    payment_terms_money(v, currency)
  end

  # "QAR 1,234.00" / "-SAR 971,000.00" -- every amount on every payment
  # screen goes through here so the unit always follows the contract
  # line's own currency instead of a hardcoded QAR.
  def payment_terms_money(amount, currency = "QAR")
    number_to_currency(amount, unit: "#{currency} ", format: "%u%n", negative_format: "-%u%n")
  end

  # Amount for the dense Project Invoices table: QAR (the default
  # currency) is shown as a bare number so large values fit the column;
  # any other currency keeps its prefix so SAR rows stay unambiguous.
  def payment_terms_amount(amount, currency = "QAR")
    return payment_terms_money(amount, currency) unless currency == "QAR"

    number_to_currency(amount, unit: "", format: "%n", negative_format: "-%n")
  end

  # Same scale as payment_terms_compact_currency but bare (no "QAR "
  # prefix, blank for zero) -- for the small value labels stacked directly
  # on top of a chart bar, where the unit is already implied by the chart.
  def payment_terms_chart_short(value)
    v = value.to_f
    return "" if v <= 0
    return "#{format('%.1f', v / 1_000_000)}M" if v >= 1_000_000

    "#{(v / 1_000).round}K"
  end

  def payment_terms_pct(value, total)
    return "0.0%" if total.to_f.zero?

    "#{format('%.1f', value.to_f / total.to_f * 100)}%"
  end

  # Matches the approved mockup's gauge thresholds exactly: on track once
  # 75%+ of what's due to date has actually been issued, a watch zone from
  # 50-74%, behind below that.
  def payment_terms_gauge_color(pct)
    return "#16a34a" if pct >= 75
    return "#d97706" if pct >= 50

    "#e11d48"
  end

  # Needle tip for the semicircle gauge (center 100,100 radius r) -- same
  # angle convention as the approved mockup: 0% points left (180deg), 100%
  # points right (0deg), sweeping up through the top at 50%.
  def payment_terms_gauge_needle(pct, r = 64)
    rad = (180 - (1.8 * pct)) * Math::PI / 180
    { x: 100 + (r * Math.cos(rad)), y: 100 - (r * Math.sin(rad)) }
  end
end
