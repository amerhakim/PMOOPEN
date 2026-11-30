class AddOnHoldAndCountryToPortfolioFacts < ActiveRecord::Migration[8.1]
  # The portfolio views learn the new "On hold" project status (status code 6) and each project's Country (the value of the
  # "Country" project attribute), so every report that asks portfolio_project_facts can filter and group by them. The new
  # column goes last, so nothing that reads the view by name changes.
  def up
    execute sql(with_country: true, with_on_hold: true)
  end

  def down
    execute "DROP VIEW IF EXISTS portfolio_project_facts"
    execute sql(with_country: false, with_on_hold: false)
  end

  private

  def lateral(alias_name, field)
    <<~SQL.squish
      LEFT JOIN LATERAL (
        SELECT COALESCE(co.value, cv.value) AS value
        FROM custom_values cv
        JOIN custom_fields cf ON cf.id = cv.custom_field_id
        LEFT JOIN custom_options co ON co.id = CASE WHEN cf.field_format = 'list' AND cv.value ~ '^[0-9]+$' THEN cv.value::bigint END
        WHERE cv.customized_type = 'Project' AND cv.customized_id = p.id AND cf.type = 'ProjectCustomField'
          AND cf.name = '#{field}' AND cv.value <> ''
        LIMIT 1) #{alias_name} ON TRUE
    SQL
  end

  def sql(with_country:, with_on_hold:)
    <<~SQL.squish
      CREATE #{with_country ? 'OR REPLACE ' : ''}VIEW portfolio_project_facts AS
      SELECT p.id AS project_id,
             p.name AS project_name,
             p.identifier AS identifier,
             p.active AS active,
             NOT p.active AS archived,
             CASE p.status_code WHEN 0 THEN 'on_track' WHEN 1 THEN 'at_risk' WHEN 2 THEN 'off_track'
                                WHEN 3 THEN 'not_started' WHEN 4 THEN 'finished' WHEN 5 THEN 'discontinued'
                                #{with_on_hold ? "WHEN 6 THEN 'on_hold'" : ''}
                                ELSE 'no_status' END AS status,
             dept.value AS department,
             cli.value AS client,
             CASE WHEN pd.start_milestone_id IS NOT NULL THEN COALESCE(sm.due_date, sm.start_date) ELSE pd.start_date END AS start_on,
             CASE WHEN pd.end_milestone_id IS NOT NULL THEN COALESCE(em.due_date, em.start_date) ELSE pd.end_date END AS end_on,
             COALESCE(con.contract_qar, 0) AS contract_qar,
             COALESCE(pa.invoiced_qar, 0) AS invoiced_qar,
             COALESCE(pa.collected_qar, 0) AS collected_qar,
             COALESCE(po.po_qar, 0) AS po_qar,
             COALESCE(po.po_count, 0) AS po_count
             #{with_country ? ', cou.value AS country' : ''}
      FROM projects p
      LEFT JOIN project_dates pd ON pd.project_id = p.id
      LEFT JOIN work_packages sm ON sm.id = pd.start_milestone_id
      LEFT JOIN work_packages em ON em.id = pd.end_milestone_id
      #{lateral('dept', 'Department')}
      #{lateral('cli', 'Client')}
      #{with_country ? lateral('cou', 'Country') : ''}
      LEFT JOIN (
        SELECT cl.project_id, SUM(cl.component_value * COALESCE(r.rate_to_qar, 1)) AS contract_qar
        FROM payment_terms_contract_lines cl
        LEFT JOIN currency_rates r ON r.code = cl.currency
        GROUP BY cl.project_id) con ON con.project_id = p.id
      LEFT JOIN (
        SELECT cl.project_id,
               SUM(pay.value * COALESCE(r.rate_to_qar, 1)) FILTER (WHERE pay.invoiced) AS invoiced_qar,
               SUM(pay.value * COALESCE(r.rate_to_qar, 1)) FILTER (WHERE pay.collected) AS collected_qar
        FROM payment_terms_payments pay
        JOIN payment_terms_contract_lines cl ON cl.id = pay.contract_line_id
        LEFT JOIN currency_rates r ON r.code = cl.currency
        WHERE NOT COALESCE(pay.cancelled, FALSE)
        GROUP BY cl.project_id) pa ON pa.project_id = p.id
      LEFT JOIN (
        SELECT o.project_id, SUM(o.total_value * COALESCE(r.rate_to_qar, 1)) AS po_qar, COUNT(*) AS po_count
        FROM vendor_management_purchase_orders o
        LEFT JOIN currency_rates r ON r.code = o.currency
        WHERE o.status <> 'cancelled'
        GROUP BY o.project_id) po ON po.project_id = p.id
      WHERE p.workspace_type = 'project' AND NOT p.templated
    SQL
  end
end
