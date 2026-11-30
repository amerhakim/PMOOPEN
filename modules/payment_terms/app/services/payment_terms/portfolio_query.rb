module PaymentTerms
  # Everything the portfolio dashboard shows, asked of the database: the three portfolio_* views (see the migration
  # CreatePortfolioReportingLayer) are filtered and summed with SQL, so the page gets numbers, not rows, and the work
  # stays in the database however much data there is.
  #
  # A PMO Director (or an admin) sees every project; a project or program manager sees the projects they manage.
  # Archived projects are always counted. A period keeps the projects that were running at any time in it; "all"
  # keeps every project, dated or not.
  class PortfolioQuery
    STATUSES = %w[finished on_track at_risk off_track not_started on_hold discontinued no_status].freeze
    MANAGER_ROLE_NAMES = ["Project Manager", "Program Manager"].freeze
    DIRECTOR_ROLE_NAME = "PMO Director".freeze
    # A group of read-only viewers (for example the Sales Director): they see every project on this page and nothing else.
    VIEWER_GROUP_NAME = "Portfolio Viewers".freeze
    PERIODS = %w[3 6 12 all custom].freeze

    # The year a project belongs to: the year in its O&D number (the 26 of 26/271) and, when the O&D has none, the year it
    # started in. A project with neither has no year. Every dashboard figure of a project follows this year.
    PROJECT_YEARS_SQL = "project_years AS (SELECT f.project_id, COALESCE(" \
                        "CASE WHEN od.value ~ '^2[0-9]/' THEN 2000 + SUBSTRING(od.value FROM 1 FOR 2)::int END, " \
                        "EXTRACT(YEAR FROM f.start_on)::int) AS project_year FROM portfolio_project_facts f " \
                        "LEFT JOIN (SELECT cv.customized_id, cv.value FROM custom_values cv JOIN custom_fields cf ON cf.id = cv.custom_field_id " \
                        "AND cf.name = 'O&D' AND cf.type = 'ProjectCustomField' WHERE cv.customized_type = 'Project') od ON od.customized_id = f.project_id)".freeze

    attr_reader :user, :period, :statuses, :department, :client, :country, :year

    def initialize(user:, params: {})
      params = params.to_h.with_indifferent_access
      @user = user
      @today = Date.current
      @period = PERIODS.include?(params[:period].to_s) ? params[:period].to_s : "all"
      @from = month_of(params[:from])
      @to = month_of(params[:to])
      @statuses = params.key?(:statuses) ? Array(params[:statuses]).map(&:to_s) & STATUSES : STATUSES
      @department = params[:department].to_s.presence
      @client = params[:client].to_s.presence
      @country = params[:country].to_s.presence
      @year = params[:year].to_s.match?(/\A(\d{4}|none)\z/) ? params[:year].to_s : nil
      @with_clients = params[:with_clients].to_s == "1"
    end

    def viewer?
      @viewer = Group.where(lastname: VIEWER_GROUP_NAME).joins(:group_users).where(group_users: { user_id: user.id }).exists? if @viewer.nil?
      @viewer
    end

    # sees every project: an admin, a PMO Director, or a member of the read-only viewers group
    def director?
      @director = user.admin? || viewer? || Member.joins(:roles).where(user_id: user.id, roles: { name: DIRECTOR_ROLE_NAME }).exists? if @director.nil?
      @director
    end

    def this_month = @today.beginning_of_month

    # [first day, last day] the period covers, or nil for "all"
    def window
      @window ||=
        case period
        when "all" then nil
        when "custom"
          from = @from || this_month
          to = @to || this_month
          from, to = to, from if from > to
          [from, to.end_of_month]
        else
          [this_month << (period.to_i - 1), this_month.end_of_month]
        end
    end

    def call
      totals = summary
      {
        meta: meta,
        totals: totals,
        statuses: status_rows,
        pipeline: pipeline,
        flow: flow,
        vendors: vendors,
        managers: managers,
        me: my_managed,
        departments: departments,
        countries: countries,
        dq: data_quality,
        options: options
      }.tap { |payload| payload[:clients] = clients if @with_clients }
    end

    # Rows for the Excel export ------------------------------------------------------------------------------------

    def manager_export_rows = manager_rows

    def project_rows
      select_all("#{cte} SELECT project_name, identifier, status, archived, department, client, country, start_on, end_on, contract_qar, " \
                 "invoiced_qar, collected_qar, po_qar, po_count FROM scoped ORDER BY project_name")
    end

    def pipeline_rows
      select_all("#{cte} SELECT s.project_name, pf.month, pf.amount_qar, pf.payments FROM portfolio_pipeline_facts pf " \
                 "JOIN scoped s ON s.project_id = pf.project_id ORDER BY pf.month, s.project_name")
    end

    def vendor_rows
      select_all("#{cte} SELECT s.project_name, vf.vendor_name, vf.po_count, vf.value_qar FROM portfolio_vendor_facts vf " \
                 "JOIN scoped s ON s.project_id = vf.project_id ORDER BY s.project_name, vf.vendor_name")
    end

    def filter_lines
      [
        ["View", viewer? ? "Viewer: all projects (read only)" : director? ? "PMO Director: all projects" : "Project Manager: your projects"],
        ["Period", period_label],
        ["Status", statuses.size == STATUSES.size ? "All statuses" : statuses.join(", ").presence || "None"],
        ["Department", department || "All departments"],
        ["Client", client || "All clients"],
        ["Country", country || "All countries"],
        ["Year", year_label],
        ["Archived projects", "Included"],
        ["Amounts", "QAR"],
        ["Exported on", @today.iso8601]
      ]
    end

    def year_label
      return "All years" if year.nil?

      year == "none" ? "No year" : year
    end

    def period_label
      return "All time" if window.nil?

      "#{window[0].strftime('%b %Y')} to #{window[1].strftime('%b %Y')}"
    end

    private

    def month_of(value)
      Date.strptime("#{value}-01", "%Y-%m-%d")
    rescue ArgumentError, TypeError
      nil
    end

    def quote(sql, *binds) = ActiveRecord::Base.sanitize_sql_array([sql, *binds])
    def select_all(sql) = ActiveRecord::Base.connection.select_all(sql).to_a

    # the projects the user may see
    def scope_sql(table = "f")
      return "TRUE" if director?

      quote("#{table}.project_id IN (SELECT m.project_id FROM members m JOIN member_roles mr ON mr.member_id = m.id " \
            "JOIN roles r ON r.id = mr.role_id WHERE r.name IN (?) AND (m.user_id = ? OR m.user_id IN " \
            "(SELECT gu.group_id FROM group_users gu WHERE gu.user_id = ?)))", MANAGER_ROLE_NAMES, user.id, user.id)
    end

    def filters_sql(with_window:, with_year: true)
      parts = [scope_sql]
      parts << (statuses.empty? ? "FALSE" : quote("f.status IN (?)", statuses))
      parts << quote("f.department = ?", department) if department
      parts << quote("f.client = ?", client) if client
      parts << quote("f.country = ?", country) if country
      parts << quote("f.start_on <= ? AND f.end_on >= ?", window[1], window[0]) if with_window && window
      parts << (year == "none" ? "py.project_year IS NULL" : quote("py.project_year = ?", year.to_i)) if with_year && year
      parts.join(" AND ")
    end

    def cte(with_window: true, with_year: true)
      "WITH #{PROJECT_YEARS_SQL}, scoped AS (SELECT f.*, py.project_year FROM portfolio_project_facts f " \
        "LEFT JOIN project_years py ON py.project_id = f.project_id WHERE #{filters_sql(with_window:, with_year:)})"
    end

    def within_window(column)
      window ? quote("#{column} BETWEEN ? AND ?", window[0], window[1]) : "#{column} IS NOT NULL"
    end

    def meta
      {
        role: viewer? ? "Viewer" : director? ? "PMO Director" : "Project Manager",
        scope: director? ? "All projects" : "Your projects",
        period: period,
        period_label: period_label,
        window: window && window.map(&:iso8601),
        this_month: this_month.strftime("%Y-%m"),
        statuses: statuses
      }
    end

    # Active, Completed and Archived never overlap, so they add up to the total: Active is neither completed nor archived,
    # Completed is the completed ones that are not archived, Archived is every archived project. "New" is something else:
    # the projects that started in the period, and they are counted in the three as well.
    def summary
      done = window ? "status = 'finished' AND #{within_window('end_on')}" : "status = 'finished'"
      row = select_all("#{cte} SELECT COUNT(*) AS projects, " \
                       "COALESCE(SUM(contract_qar), 0) AS contract, COALESCE(SUM(invoiced_qar), 0) AS invoiced, " \
                       "COALESCE(SUM(collected_qar), 0) AS collected, COALESCE(SUM(po_qar), 0) AS po, " \
                       "COALESCE(SUM(po_count), 0) AS po_count, COUNT(*) FILTER (WHERE archived) AS archived, " \
                       "COUNT(*) FILTER (WHERE status <> 'finished' AND NOT archived) AS active, " \
                       "COUNT(*) FILTER (WHERE #{within_window('start_on')}) AS new_projects, " \
                       "COUNT(*) FILTER (WHERE status = 'finished' AND NOT archived) AS completed, " \
                       "COUNT(*) FILTER (WHERE #{done}) AS finished_in_period FROM scoped").first
      undated = select_all("#{cte(with_window: false)} SELECT COUNT(*) AS n FROM scoped WHERE start_on IS NULL OR end_on IS NULL").first["n"].to_i
      overdue = select_all("#{cte} SELECT COALESCE(SUM(pf.amount_qar), 0) AS amount, COALESCE(SUM(pf.payments), 0) AS payments " \
                           "FROM portfolio_pipeline_facts pf JOIN scoped s ON s.project_id = pf.project_id " \
                           "WHERE pf.month < #{quote('?', this_month)}").first
      contract = row["contract"].to_f
      invoiced = row["invoiced"].to_f
      collected = row["collected"].to_f
      {
        projects: row["projects"].to_i, archived: row["archived"].to_i, active: row["active"].to_i,
        new_projects: row["new_projects"].to_i, completed: row["completed"].to_i,
        finished_in_period: row["finished_in_period"].to_i, undated: undated,
        contract: contract, invoiced: invoiced, collected: collected,
        waiting: invoiced - collected, not_invoiced: contract - invoiced,
        overdue: overdue["amount"].to_f, overdue_payments: overdue["payments"].to_i,
        po: row["po"].to_f, po_count: row["po_count"].to_i
      }
    end

    def status_rows
      select_all("#{cte} SELECT status, COUNT(*) AS n, COALESCE(SUM(contract_qar), 0) AS contract FROM scoped " \
                 "GROUP BY status ORDER BY n DESC").map { |r| { status: r["status"], count: r["n"].to_i, contract: r["contract"].to_f } }
    end

    # payments still to be invoiced: what is late, and month by month what is coming
    def pipeline
      rows = select_all("#{cte} SELECT pf.month, SUM(pf.amount_qar) AS amount, SUM(pf.payments) AS payments " \
                        "FROM portfolio_pipeline_facts pf JOIN scoped s ON s.project_id = pf.project_id " \
                        "GROUP BY pf.month ORDER BY pf.month")
      by_month = rows.to_h { |r| [r["month"].to_date, r["amount"].to_f] }
      late = rows.select { |r| r["month"].to_date < this_month }
      months =
        if period == "custom"
          first = window[0].beginning_of_month
          Array.new([(window[1].year * 12 + window[1].month) - (first.year * 12 + first.month) + 1, 24].min) { |i| first >> i }
        else
          Array.new(period == "all" ? 12 : period.to_i) { |i| this_month >> i }
        end
      {
        overdue: late.sum { |r| r["amount"].to_f }, overdue_payments: late.sum { |r| r["payments"].to_i },
        show_overdue: period != "custom",
        months: months.map { |m| { month: m.strftime("%Y-%m"), amount: by_month[m].to_f, late: m < this_month } }
      }
    end

    # projects started and completed, per month, for the last 12 months of the period
    def flow
      last = window ? window[1].beginning_of_month : this_month
      first = [window ? window[0].beginning_of_month : this_month << 11, last << 11].max
      months = Array.new((last.year * 12 + last.month) - (first.year * 12 + first.month) + 1) { |i| first >> i }
      from_to = [first, last.end_of_month]
      started = select_all("#{cte} SELECT DATE_TRUNC('month', start_on)::date AS m, COUNT(*) AS n FROM scoped " \
                           "WHERE #{quote('start_on BETWEEN ? AND ?', *from_to)} GROUP BY 1").to_h { |r| [r["m"].to_date, r["n"].to_i] }
      finished = select_all("#{cte} SELECT DATE_TRUNC('month', end_on)::date AS m, COUNT(*) AS n FROM scoped " \
                            "WHERE status = 'finished' AND #{quote('end_on BETWEEN ? AND ?', *from_to)} GROUP BY 1").to_h { |r| [r["m"].to_date, r["n"].to_i] }
      months.map { |m| { month: m.strftime("%Y-%m"), new: started[m].to_i, completed: finished[m].to_i } }
    end

    # who manages the projects shown, ranked by contract value (a project with two managers counts for both)
    # the top 15, and the user himself when he manages projects (a PMO Director may be a project manager too)
    def managers
      shown = manager_rows.first(15)
      mine = manager_rows.find { |row| row[:me] }
      shown << mine if mine && shown.exclude?(mine)
      shown
    end

    # what the user manages himself, whoever else's projects he sees
    def my_managed
      manager_rows.find { |row| row[:me] } || { id: user.id, name: user.name, projects: 0, active: 0, contract: 0.0, collected: 0.0, color: nil, me: true }
    end

    # Each of the (up to 8) biggest managers has a colour of his own. The colour stays with the person, whatever the
    # filters: it depends only on who the user may see, and on the managers' user ids.
    def color_slots
      @color_slots ||= begin
        biggest = select_all("SELECT mf.user_id AS id FROM portfolio_manager_facts mf JOIN portfolio_project_facts f ON f.project_id = mf.project_id " \
                             "WHERE #{scope_sql} GROUP BY mf.user_id ORDER BY SUM(f.contract_qar) DESC, mf.user_id LIMIT 8").map { |r| r["id"].to_i }
        biggest.sort.each_with_index.to_h { |id, i| [id, i + 1] }
      end
    end

    def manager_rows
      @manager_rows ||= load_manager_rows
    end

    def load_manager_rows
      select_all("#{cte} SELECT mf.user_id, mf.manager_name AS name, COUNT(*) AS projects, " \
                 "COUNT(*) FILTER (WHERE s.status <> 'finished' AND NOT s.archived) AS active, " \
                 "COALESCE(SUM(s.contract_qar), 0) AS contract, COALESCE(SUM(s.collected_qar), 0) AS collected " \
                 "FROM portfolio_manager_facts mf JOIN scoped s ON s.project_id = mf.project_id " \
                 "GROUP BY mf.user_id, mf.manager_name ORDER BY contract DESC, name").map do |r|
        id = r["user_id"].to_i
        { id: id, name: r["name"], projects: r["projects"].to_i, active: r["active"].to_i,
          contract: r["contract"].to_f, collected: r["collected"].to_f, color: color_slots[id], me: id == user.id }
      end
    end

    # The By client tab: one row per client with its projects, money and open receivables, and the projects behind each row.
    # Open receivables are the invoiced payments not yet collected, split by how old their expected invoice date is: up to a
    # year (collect), over a year (verify), no date (fix) or a date still to come (wait).
    def clients
      { rows: client_rows, projects: client_projects, year_totals: year_totals, heat: client_heat }
    end

    def client_rows
      ar = client_receivables
      select_all("#{cte} SELECT COALESCE(client, '') AS name, COUNT(*) AS projects, " \
                 "COUNT(*) FILTER (WHERE status <> 'finished' AND NOT archived) AS active, COALESCE(SUM(contract_qar), 0) AS contract, " \
                 "COALESCE(SUM(invoiced_qar), 0) AS invoiced, COALESCE(SUM(collected_qar), 0) AS collected, " \
                 "MIN(project_year) AS first_year, MAX(project_year) AS last_year FROM scoped GROUP BY 1 ORDER BY contract DESC, name").map do |r|
        balance = ar[r["name"]] || {}
        { name: r["name"], projects: r["projects"].to_i, active: r["active"].to_i, contract: r["contract"].to_f,
          invoiced: r["invoiced"].to_f, collected: r["collected"].to_f, first_year: r["first_year"]&.to_i, last_year: r["last_year"]&.to_i,
          collect: balance[:collect].to_f, verify: balance[:verify].to_f, fix: balance[:fix].to_f, wait: balance[:wait].to_f }
      end
    end

    def client_receivables
      today = "#{quote('?', @today)}::date"
      amount = "pay.value * COALESCE(r.rate_to_qar, 1)"
      select_all("#{cte} SELECT COALESCE(s.client, '') AS name, " \
                 "COALESCE(SUM(#{amount}) FILTER (WHERE pay.expected_invoice_date IS NULL), 0) AS fix, " \
                 "COALESCE(SUM(#{amount}) FILTER (WHERE pay.expected_invoice_date >= #{today}), 0) AS wait, " \
                 "COALESCE(SUM(#{amount}) FILTER (WHERE pay.expected_invoice_date < #{today} AND #{today} - pay.expected_invoice_date > 365), 0) AS verify, " \
                 "COALESCE(SUM(#{amount}) FILTER (WHERE pay.expected_invoice_date < #{today} AND #{today} - pay.expected_invoice_date <= 365), 0) AS collect " \
                 "FROM payment_terms_payments pay JOIN payment_terms_contract_lines cl ON cl.id = pay.contract_line_id " \
                 "JOIN scoped s ON s.project_id = cl.project_id LEFT JOIN currency_rates r ON r.code = cl.currency " \
                 "WHERE NOT COALESCE(pay.cancelled, FALSE) AND pay.invoiced AND NOT pay.collected GROUP BY 1")
        .to_h { |r| [r["name"], { fix: r["fix"], wait: r["wait"], verify: r["verify"], collect: r["collect"] }] }
    end

    def client_projects
      select_all("#{cte} SELECT project_id, identifier, project_name AS name, COALESCE(client, '') AS client, status, archived, " \
                 "contract_qar AS contract, collected_qar AS collected FROM scoped ORDER BY contract_qar DESC, project_name").map do |r|
        { id: r["project_id"].to_i, identifier: r["identifier"], name: r["name"], client: r["client"], status: r["status"],
          archived: r["archived"] == true || r["archived"] == "t", contract: r["contract"].to_f, collected: r["collected"].to_f }
      end
    end

    # contract value per project year, with every filter but the year (they are the chips that choose the year)
    def year_totals
      select_all("#{cte(with_year: false)} SELECT project_year AS year, COUNT(*) AS projects, COALESCE(SUM(contract_qar), 0) AS contract " \
                 "FROM scoped GROUP BY 1 ORDER BY 1 NULLS LAST").map { |r| { year: r["year"]&.to_i, projects: r["projects"].to_i, contract: r["contract"].to_f } }
    end

    # contract value of the ten biggest clients in each of the last five years, with every filter but the year
    def client_heat
      rows = select_all("#{cte(with_year: false)} SELECT COALESCE(client, '') AS name, project_year AS year, SUM(contract_qar) AS contract " \
                        "FROM scoped GROUP BY 1, 2")
      top = rows.group_by { |r| r["name"] }.transform_values { |list| list.sum { |r| r["contract"].to_f } }.max_by(10) { |_, total| total }.map(&:first)
      first_year = @today.year - 4
      rows.select { |r| top.include?(r["name"]) && r["year"] && r["year"].to_i >= first_year }
          .map { |r| { name: r["name"], year: r["year"].to_i, contract: r["contract"].to_f } }
    end

    def year_options
      select_all("WITH #{PROJECT_YEARS_SQL} SELECT DISTINCT py.project_year AS v FROM portfolio_project_facts f " \
                 "JOIN project_years py ON py.project_id = f.project_id WHERE #{scope_sql} ORDER BY 1 NULLS LAST").map { |r| r["v"]&.to_i }
    end

    def vendors
      select_all("#{cte} SELECT vf.vendor_name AS name, SUM(vf.value_qar) AS value, SUM(vf.po_count) AS pos " \
                 "FROM portfolio_vendor_facts vf JOIN scoped s ON s.project_id = vf.project_id " \
                 "GROUP BY vf.vendor_name ORDER BY value DESC LIMIT 8").map { |r| { name: r["name"], value: r["value"].to_f, pos: r["pos"].to_i } }
    end

    def departments = group_summary("department")

    def countries = group_summary("country")

    # the projects, contract value, invoiced and collected of each value of `column` (department or country)
    def group_summary(column)
      overdue = select_all("#{cte} SELECT COALESCE(s.#{column}, '') AS name, SUM(pf.amount_qar) AS amount " \
                           "FROM portfolio_pipeline_facts pf JOIN scoped s ON s.project_id = pf.project_id " \
                           "WHERE pf.month < #{quote('?', this_month)} GROUP BY 1").to_h { |r| [r["name"], r["amount"].to_f] }
      select_all("#{cte} SELECT COALESCE(#{column}, '') AS name, COUNT(*) AS n, SUM(contract_qar) AS contract, " \
                 "SUM(invoiced_qar) AS invoiced, SUM(collected_qar) AS collected FROM scoped GROUP BY 1 ORDER BY contract DESC").map do |r|
        { name: r["name"], projects: r["n"].to_i, contract: r["contract"].to_f, invoiced: r["invoiced"].to_f,
          collected: r["collected"].to_f, overdue: overdue[r["name"]].to_f }
      end
    end

    # what is missing from the data, over everything the user may see (the filters above do not apply)
    def data_quality
      row = select_all("SELECT COUNT(*) AS projects, COUNT(*) FILTER (WHERE status = 'no_status') AS no_status, " \
                       "COALESCE(SUM(contract_qar) FILTER (WHERE status = 'no_status'), 0) AS no_status_contract, " \
                       "COUNT(*) FILTER (WHERE start_on IS NULL OR end_on IS NULL) AS no_dates, " \
                       "COUNT(*) FILTER (WHERE department IS NULL) AS no_department, " \
                       "COUNT(*) FILTER (WHERE client IS NULL) AS no_client, " \
                       "COUNT(*) FILTER (WHERE country IS NULL) AS no_country, " \
                       "COUNT(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM portfolio_manager_facts mf WHERE mf.project_id = f.project_id)) AS no_manager " \
                       "FROM portfolio_project_facts f WHERE #{scope_sql}").first
      pay = select_all("SELECT COALESCE(SUM(pay.value * COALESCE(r.rate_to_qar, 1)) FILTER (WHERE NOT pay.invoiced AND pay.expected_invoice_date IS NULL), 0) AS no_invoice_date, " \
                       "COUNT(*) FILTER (WHERE pay.collected AND pay.actual_collection_date IS NULL) AS no_collection_date " \
                       "FROM payment_terms_payments pay JOIN payment_terms_contract_lines cl ON cl.id = pay.contract_line_id " \
                       "LEFT JOIN currency_rates r ON r.code = cl.currency " \
                       "WHERE NOT COALESCE(pay.cancelled, FALSE) AND cl.project_id IN (SELECT f.project_id FROM portfolio_project_facts f WHERE #{scope_sql})").first
      {
        projects: row["projects"].to_i, no_status: row["no_status"].to_i, no_status_contract: row["no_status_contract"].to_f,
        no_dates: row["no_dates"].to_i, no_manager: row["no_manager"].to_i, no_department: row["no_department"].to_i, no_client: row["no_client"].to_i, no_country: row["no_country"].to_i,
        no_invoice_date: pay["no_invoice_date"].to_f, no_collection_date: pay["no_collection_date"].to_i
      }
    end

    def options
      pick = lambda do |column|
        select_all("SELECT DISTINCT #{column} AS v FROM portfolio_project_facts f WHERE #{scope_sql} AND #{column} IS NOT NULL ORDER BY 1").map { |r| r["v"] }
      end
      { departments: pick.call("department"), clients: pick.call("client"), countries: country_names(scope_sql), years: year_options }
    end

    # the countries of the projects `where` selects, in the order of the Country drop-down: Qatar, Saudi Arabia, Kuwait, the
    # other Gulf Cooperation Council countries, then all the others
    def country_names(where)
      select_all("SELECT x.v FROM (SELECT DISTINCT f.country AS v FROM portfolio_project_facts f WHERE #{where} AND f.country IS NOT NULL) x " \
                 "LEFT JOIN (SELECT co.value, MIN(co.position) AS position FROM custom_options co JOIN custom_fields cf ON cf.id = co.custom_field_id " \
                 "WHERE cf.name = 'Country' AND cf.type = 'ProjectCustomField' GROUP BY co.value) o ON o.value = x.v " \
                 "ORDER BY o.position NULLS LAST, x.v").map { |r| r["v"] }
    end
  end
end
