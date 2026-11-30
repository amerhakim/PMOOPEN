module PaymentTerms
  # The "PMO - All Projects - High-Level Status" report: one row per project with what the PMO sheet had (project manager,
  # country, customer, project, status, start, expected completion, value, remarks) -- every column read from the project
  # itself, the remarks being the project's Status Description.
  #
  # Same visibility as the portfolio dashboard (a PMO Director or admin sees every project, a project or program manager
  # the projects they manage) and the same state rules as everywhere else: Archived = the project is archived,
  # Completed = status Completed and not archived, Active = neither. "All" is the three together. The work is done by the
  # database in one query, whatever the number of projects.
  class HighLevelStatusQuery < PortfolioQuery
    STATES = %w[all active archived completed].freeze
    LIMIT = 1000
    # the column filters of the list (one per column, the way the Project invoices list has them)
    FILTERS = %i[project o_and_d manager customer country status start end value description].freeze
    SORTS = {
      "project" => "t.project_name", "o_and_d" => "t.o_and_d", "customer" => "t.client", "manager" => "t.managers",
      "country" => "t.country", "status" => "t.status", "start" => "t.start_on", "end" => "t.end_on", "value" => "t.contract_qar"
    }.freeze
    Row = Struct.new(:project_id, :project_name, :identifier, :status, :archived, :client, :country, :start_on, :end_on, :value_qar,
                     :description, :o_and_d, :managers, keyword_init: true)
    Result = Struct.new(:rows, :total_count, :total_value, :managers, :countries, :truncated, keyword_init: true)

    attr_reader :state, :filters, :sort, :dir

    def initialize(user:, state: "all", params: {})
      super(user:, params: { period: "all" })
      p = params.to_h.with_indifferent_access
      @state = STATES.include?(state.to_s) ? state.to_s : "all"
      @filters = FILTERS.index_with { |key| p[key].is_a?(Array) ? nil : p[key].to_s.strip.presence }
      @filters[:status] = Array(p[:status]).map(&:to_s).select { |status| (STATUSES + ["archived"]).include?(status) }.uniq.presence # one or several; "archived" adds the archived projects
      %i[start end].each { |key| @filters[key] = nil unless @filters[key].to_s.match?(/\A\d{4}-\d{2}\z/) }
      @filters[:value] = nil unless @filters[:value].to_s.match?(/\A\d+(\.\d+)?\z/)
      @sort = SORTS.key?(p[:sort].to_s) ? p[:sort].to_s : "project"
      @dir = p[:dir].to_s == "desc" ? "desc" : "asc"
    end

    def filtered? = filters.values.any?(&:present?)

    # `limit: nil` for the Excel export (everything)
    def call(limit: LIMIT)
      sql = "WITH scoped AS (SELECT f.* FROM portfolio_project_facts f WHERE #{scope_sql} AND #{state_sql}) " \
            "SELECT t.*, COUNT(*) OVER () AS total_count, COALESCE(SUM(t.contract_qar) OVER (), 0) AS total_value " \
            "FROM (#{projects_sql}) t WHERE #{filter_sql} ORDER BY #{SORTS.fetch(sort)} #{dir.upcase} NULLS LAST, t.project_name, t.project_id"
      sql += " LIMIT #{limit.to_i}" if limit
      raw = select_all(sql)
      total = raw.first ? raw.first["total_count"].to_i : 0
      Result.new(rows: raw.map { |r| to_row(r) }, total_count: total, total_value: raw.first ? raw.first["total_value"].to_f : 0.0,
                 managers: manager_names, countries: country_names("#{scope_sql} AND #{state_sql}"), truncated: limit && total > limit)
    end

    private

    def state_sql
      case state
      when "archived" then "f.archived"
      when "completed" then "(NOT f.archived AND f.status = 'finished')"
      when "active" then "(NOT f.archived AND f.status <> 'finished')"
      else "TRUE"
      end
    end

    def projects_sql
      od = ProjectCustomField.where(name: "O&D").pick(:id)
      o_and_d = od ? "(SELECT cv.value FROM custom_values cv WHERE cv.customized_type = 'Project' AND cv.customized_id = s.project_id " \
                     "AND cv.custom_field_id = #{od.to_i} AND cv.value <> '' LIMIT 1)" : "NULL"
      "SELECT s.project_id, s.project_name, s.identifier, s.status, s.archived, s.client, s.country, s.start_on, s.end_on, s.contract_qar, " \
      "p.status_explanation AS description, #{o_and_d} AS o_and_d, #{managers_sql} AS managers " \
      "FROM scoped s JOIN projects p ON p.id = s.project_id"
    end

    def managers_sql
      "(SELECT string_agg(n, ', ' ORDER BY n) FROM (SELECT DISTINCT TRIM(u.firstname || ' ' || u.lastname) AS n FROM members m " \
      "JOIN member_roles mr ON mr.member_id = m.id JOIN roles r ON r.id = mr.role_id JOIN users u ON u.id = m.user_id " \
      "WHERE m.project_id = s.project_id AND r.name = 'Project Manager') x)"
    end

    def like(column, value) = quote("#{column} ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(value)}%")

    def filter_sql
      f = filters
      parts = ["TRUE"]
      parts << like("t.project_name", f[:project]) if f[:project]
      parts << like("t.o_and_d", f[:o_and_d]) if f[:o_and_d]
      parts << like("t.managers", f[:manager]) if f[:manager]
      parts << like("t.client", f[:customer]) if f[:customer]
      parts << like("t.description", f[:description]) if f[:description]
      parts << quote("t.country = ?", f[:country]) if f[:country]
      if f[:status]
        phases = f[:status] - ["archived"]
        any = []
        any << quote("t.status IN (?)", phases) if phases.any?
        any << "t.archived" if f[:status].include?("archived")
        parts << "(#{any.join(' OR ')})"
      end
      parts << quote("TO_CHAR(t.start_on, 'YYYY-MM') = ?", f[:start]) if f[:start]
      parts << quote("TO_CHAR(t.end_on, 'YYYY-MM') = ?", f[:end]) if f[:end]
      parts << quote("t.contract_qar >= ?", f[:value].to_f) if f[:value]
      parts.join(" AND ")
    end

    # the project managers of the projects in this state, for the drop-down
    def manager_names
      select_all("WITH scoped AS (SELECT f.* FROM portfolio_project_facts f WHERE #{scope_sql} AND #{state_sql}) " \
                 "SELECT DISTINCT TRIM(u.firstname || ' ' || u.lastname) AS n FROM scoped s JOIN members m ON m.project_id = s.project_id " \
                 "JOIN member_roles mr ON mr.member_id = m.id JOIN roles r ON r.id = mr.role_id JOIN users u ON u.id = m.user_id " \
                 "WHERE r.name = 'Project Manager' ORDER BY n").map { |r| r["n"] }
    end

    def to_row(r)
      Row.new(project_id: r["project_id"].to_i, project_name: r["project_name"], identifier: r["identifier"], status: r["status"],
              archived: r["archived"] == true || r["archived"] == "t", client: r["client"], country: r["country"],
              start_on: r["start_on"]&.to_date, end_on: r["end_on"]&.to_date, value_qar: r["contract_qar"]&.to_f,
              description: r["description"].presence, o_and_d: r["o_and_d"], managers: r["managers"])
    end
  end
end
