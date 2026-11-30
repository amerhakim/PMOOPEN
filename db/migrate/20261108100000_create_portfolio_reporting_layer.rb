class CreatePortfolioReportingLayer < ActiveRecord::Migration[8.1]
  # The analysis behind the portfolio dashboard lives in the database: one table of exchange rates and three views that
  # turn projects, contracts, payments and purchase orders into facts (one row per project, per project and month, per
  # project and vendor), all in QAR. The dashboard, its Excel export and any other report ask these views with plain SQL
  # (filters, GROUP BY), so the work stays in the database as the data grows. If the volume ever calls for it, the views
  # can become materialized views refreshed by a job without touching a single query.
  RATES = { "QAR" => 1.0, "SAR" => 0.970667, "USD" => 3.64, "OMR" => 9.46684 }.freeze

  def up
    create_table :currency_rates, id: false do |t|
      t.string :code, null: false
      t.decimal :rate_to_qar, precision: 14, scale: 6, null: false
      t.timestamps
    end
    add_index :currency_rates, :code, unique: true

    RATES.each do |code, rate|
      execute "INSERT INTO currency_rates (code, rate_to_qar, created_at, updated_at) " \
              "VALUES ('#{code}', #{rate}, NOW(), NOW()) ON CONFLICT (code) DO NOTHING"
    end

    # what the dashboard reads most: payments of a contract line by their flags and dates
    add_index :payment_terms_payments, %i[contract_line_id invoiced collected], name: "idx_pt_payments_line_flags"
    add_index :payment_terms_payments, :expected_invoice_date, where: "invoiced = FALSE",
                                                               name: "idx_pt_payments_open_by_expected_invoice"

    execute <<~SQL.squish
      CREATE VIEW portfolio_project_facts AS
      SELECT p.id AS project_id,
             p.name AS project_name,
             p.identifier AS identifier,
             p.active AS active,
             NOT p.active AS archived,
             CASE p.status_code WHEN 0 THEN 'on_track' WHEN 1 THEN 'at_risk' WHEN 2 THEN 'off_track'
                                WHEN 3 THEN 'not_started' WHEN 4 THEN 'finished' WHEN 5 THEN 'discontinued'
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
      FROM projects p
      LEFT JOIN project_dates pd ON pd.project_id = p.id
      LEFT JOIN work_packages sm ON sm.id = pd.start_milestone_id
      LEFT JOIN work_packages em ON em.id = pd.end_milestone_id
      LEFT JOIN LATERAL (
        SELECT COALESCE(co.value, cv.value) AS value
        FROM custom_values cv
        JOIN custom_fields cf ON cf.id = cv.custom_field_id
        LEFT JOIN custom_options co ON co.id = CASE WHEN cf.field_format = 'list' AND cv.value ~ '^[0-9]+$' THEN cv.value::bigint END
        WHERE cv.customized_type = 'Project' AND cv.customized_id = p.id AND cf.type = 'ProjectCustomField'
          AND cf.name = 'Department' AND cv.value <> ''
        LIMIT 1) dept ON TRUE
      LEFT JOIN LATERAL (
        SELECT COALESCE(co.value, cv.value) AS value
        FROM custom_values cv
        JOIN custom_fields cf ON cf.id = cv.custom_field_id
        LEFT JOIN custom_options co ON co.id = CASE WHEN cf.field_format = 'list' AND cv.value ~ '^[0-9]+$' THEN cv.value::bigint END
        WHERE cv.customized_type = 'Project' AND cv.customized_id = p.id AND cf.type = 'ProjectCustomField'
          AND cf.name = 'Client' AND cv.value <> ''
        LIMIT 1) cli ON TRUE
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

    # payments still to be invoiced, by the month they are expected to be invoiced
    execute <<~SQL.squish
      CREATE VIEW portfolio_pipeline_facts AS
      SELECT cl.project_id AS project_id,
             DATE_TRUNC('month', pay.expected_invoice_date)::date AS month,
             SUM(pay.value * COALESCE(r.rate_to_qar, 1)) AS amount_qar,
             COUNT(*) AS payments
      FROM payment_terms_payments pay
      JOIN payment_terms_contract_lines cl ON cl.id = pay.contract_line_id
      LEFT JOIN currency_rates r ON r.code = cl.currency
      WHERE NOT pay.invoiced AND NOT COALESCE(pay.cancelled, FALSE) AND pay.expected_invoice_date IS NOT NULL
      GROUP BY cl.project_id, DATE_TRUNC('month', pay.expected_invoice_date)
    SQL

    execute <<~SQL.squish
      CREATE VIEW portfolio_vendor_facts AS
      SELECT o.project_id AS project_id,
             o.vendor_id AS vendor_id,
             v.name AS vendor_name,
             COUNT(*) AS po_count,
             SUM(o.total_value * COALESCE(r.rate_to_qar, 1)) AS value_qar
      FROM vendor_management_purchase_orders o
      JOIN vendor_management_vendors v ON v.id = o.vendor_id
      LEFT JOIN currency_rates r ON r.code = o.currency
      WHERE o.status <> 'cancelled'
      GROUP BY o.project_id, o.vendor_id, v.name
    SQL
  end

  def down
    execute "DROP VIEW IF EXISTS portfolio_vendor_facts"
    execute "DROP VIEW IF EXISTS portfolio_pipeline_facts"
    execute "DROP VIEW IF EXISTS portfolio_project_facts"
    remove_index :payment_terms_payments, name: "idx_pt_payments_open_by_expected_invoice"
    remove_index :payment_terms_payments, name: "idx_pt_payments_line_flags"
    drop_table :currency_rates
  end
end
