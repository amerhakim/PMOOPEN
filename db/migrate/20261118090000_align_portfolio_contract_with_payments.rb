class AlignPortfolioContractWithPayments < ActiveRecord::Migration[8.1]
  # One source of truth for the money on every dashboard. The portfolio views used to take a project's "contract" from the typed
  # value of its contract lines, while Invoice Analysis and the project lists add up the live (not cancelled) payments, so a
  # discount (a negative payment) or a payment edited after the line was typed made the dashboards disagree. The contract of a
  # project in the portfolio views is now the sum of its live payments (a line without payments keeps its typed value). Same
  # columns, same order, so nothing that reads the view by name changes.
  def up
    execute <<~'SQL'
CREATE OR REPLACE VIEW portfolio_project_facts AS
 SELECT p.id AS project_id,
    p.name AS project_name,
    p.identifier,
    p.active,
    NOT p.active AS archived,
        CASE p.status_code
            WHEN 0 THEN 'on_track'::text
            WHEN 1 THEN 'at_risk'::text
            WHEN 2 THEN 'off_track'::text
            WHEN 3 THEN 'not_started'::text
            WHEN 4 THEN 'finished'::text
            WHEN 5 THEN 'discontinued'::text
            WHEN 6 THEN 'on_hold'::text
            ELSE 'no_status'::text
        END AS status,
    dept.value AS department,
    cli.value AS client,
        CASE
            WHEN pd.start_milestone_id IS NOT NULL THEN COALESCE(sm.due_date, sm.start_date)
            ELSE pd.start_date
        END AS start_on,
        CASE
            WHEN pd.end_milestone_id IS NOT NULL THEN COALESCE(em.due_date, em.start_date)
            ELSE pd.end_date
        END AS end_on,
    COALESCE(con.contract_qar, 0::numeric) AS contract_qar,
    COALESCE(pa.invoiced_qar, 0::numeric) AS invoiced_qar,
    COALESCE(pa.collected_qar, 0::numeric) AS collected_qar,
    COALESCE(po.po_qar, 0::numeric) AS po_qar,
    COALESCE(po.po_count, 0::bigint) AS po_count,
    cou.value AS country
   FROM projects p
     LEFT JOIN project_dates pd ON pd.project_id = p.id
     LEFT JOIN work_packages sm ON sm.id = pd.start_milestone_id
     LEFT JOIN work_packages em ON em.id = pd.end_milestone_id
     LEFT JOIN LATERAL ( SELECT COALESCE(co.value, cv.value) AS value
           FROM custom_values cv
             JOIN custom_fields cf ON cf.id = cv.custom_field_id
             LEFT JOIN custom_options co ON co.id =
                CASE
                    WHEN cf.field_format::text = 'list'::text AND cv.value ~ '^[0-9]+$'::text THEN cv.value::bigint
                    ELSE NULL::bigint
                END
          WHERE cv.customized_type::text = 'Project'::text AND cv.customized_id = p.id AND cf.type::text = 'ProjectCustomField'::text AND cf.name::text = 'Department'::text AND cv.value <> ''::text
         LIMIT 1) dept ON true
     LEFT JOIN LATERAL ( SELECT COALESCE(co.value, cv.value) AS value
           FROM custom_values cv
             JOIN custom_fields cf ON cf.id = cv.custom_field_id
             LEFT JOIN custom_options co ON co.id =
                CASE
                    WHEN cf.field_format::text = 'list'::text AND cv.value ~ '^[0-9]+$'::text THEN cv.value::bigint
                    ELSE NULL::bigint
                END
          WHERE cv.customized_type::text = 'Project'::text AND cv.customized_id = p.id AND cf.type::text = 'ProjectCustomField'::text AND cf.name::text = 'Client'::text AND cv.value <> ''::text
         LIMIT 1) cli ON true
     LEFT JOIN LATERAL ( SELECT COALESCE(co.value, cv.value) AS value
           FROM custom_values cv
             JOIN custom_fields cf ON cf.id = cv.custom_field_id
             LEFT JOIN custom_options co ON co.id =
                CASE
                    WHEN cf.field_format::text = 'list'::text AND cv.value ~ '^[0-9]+$'::text THEN cv.value::bigint
                    ELSE NULL::bigint
                END
          WHERE cv.customized_type::text = 'Project'::text AND cv.customized_id = p.id AND cf.type::text = 'ProjectCustomField'::text AND cf.name::text = 'Country'::text AND cv.value <> ''::text
         LIMIT 1) cou ON true
     LEFT JOIN ( SELECT cl.project_id,
            sum(COALESCE(ps.live_value, cl.component_value) * COALESCE(r.rate_to_qar, 1::numeric)) AS contract_qar
           FROM payment_terms_contract_lines cl
             LEFT JOIN ( SELECT pay.contract_line_id, sum(pay.value) AS live_value
                   FROM payment_terms_payments pay
                  WHERE NOT COALESCE(pay.cancelled, false)
                  GROUP BY pay.contract_line_id) ps ON ps.contract_line_id = cl.id
             LEFT JOIN currency_rates r ON r.code::text = cl.currency::text
          GROUP BY cl.project_id) con ON con.project_id = p.id
     LEFT JOIN ( SELECT cl.project_id,
            sum(pay.value * COALESCE(r.rate_to_qar, 1::numeric)) FILTER (WHERE pay.invoiced) AS invoiced_qar,
            sum(pay.value * COALESCE(r.rate_to_qar, 1::numeric)) FILTER (WHERE pay.collected) AS collected_qar
           FROM payment_terms_payments pay
             JOIN payment_terms_contract_lines cl ON cl.id = pay.contract_line_id
             LEFT JOIN currency_rates r ON r.code::text = cl.currency::text
          WHERE NOT COALESCE(pay.cancelled, false)
          GROUP BY cl.project_id) pa ON pa.project_id = p.id
     LEFT JOIN ( SELECT o.project_id,
            sum(o.total_value * COALESCE(r.rate_to_qar, 1::numeric)) AS po_qar,
            count(*) AS po_count
           FROM vendor_management_purchase_orders o
             LEFT JOIN currency_rates r ON r.code::text = o.currency::text
          WHERE o.status::text <> 'cancelled'::text
          GROUP BY o.project_id) po ON po.project_id = p.id
  WHERE p.workspace_type::text = 'project'::text AND NOT p.templated;
    SQL
  end

  def down
    execute <<~'SQL'
CREATE OR REPLACE VIEW portfolio_project_facts AS
SELECT p.id AS project_id,
    p.name AS project_name,
    p.identifier,
    p.active,
    NOT p.active AS archived,
        CASE p.status_code
            WHEN 0 THEN 'on_track'::text
            WHEN 1 THEN 'at_risk'::text
            WHEN 2 THEN 'off_track'::text
            WHEN 3 THEN 'not_started'::text
            WHEN 4 THEN 'finished'::text
            WHEN 5 THEN 'discontinued'::text
            WHEN 6 THEN 'on_hold'::text
            ELSE 'no_status'::text
        END AS status,
    dept.value AS department,
    cli.value AS client,
        CASE
            WHEN pd.start_milestone_id IS NOT NULL THEN COALESCE(sm.due_date, sm.start_date)
            ELSE pd.start_date
        END AS start_on,
        CASE
            WHEN pd.end_milestone_id IS NOT NULL THEN COALESCE(em.due_date, em.start_date)
            ELSE pd.end_date
        END AS end_on,
    COALESCE(con.contract_qar, 0::numeric) AS contract_qar,
    COALESCE(pa.invoiced_qar, 0::numeric) AS invoiced_qar,
    COALESCE(pa.collected_qar, 0::numeric) AS collected_qar,
    COALESCE(po.po_qar, 0::numeric) AS po_qar,
    COALESCE(po.po_count, 0::bigint) AS po_count,
    cou.value AS country
   FROM projects p
     LEFT JOIN project_dates pd ON pd.project_id = p.id
     LEFT JOIN work_packages sm ON sm.id = pd.start_milestone_id
     LEFT JOIN work_packages em ON em.id = pd.end_milestone_id
     LEFT JOIN LATERAL ( SELECT COALESCE(co.value, cv.value) AS value
           FROM custom_values cv
             JOIN custom_fields cf ON cf.id = cv.custom_field_id
             LEFT JOIN custom_options co ON co.id =
                CASE
                    WHEN cf.field_format::text = 'list'::text AND cv.value ~ '^[0-9]+$'::text THEN cv.value::bigint
                    ELSE NULL::bigint
                END
          WHERE cv.customized_type::text = 'Project'::text AND cv.customized_id = p.id AND cf.type::text = 'ProjectCustomField'::text AND cf.name::text = 'Department'::text AND cv.value <> ''::text
         LIMIT 1) dept ON true
     LEFT JOIN LATERAL ( SELECT COALESCE(co.value, cv.value) AS value
           FROM custom_values cv
             JOIN custom_fields cf ON cf.id = cv.custom_field_id
             LEFT JOIN custom_options co ON co.id =
                CASE
                    WHEN cf.field_format::text = 'list'::text AND cv.value ~ '^[0-9]+$'::text THEN cv.value::bigint
                    ELSE NULL::bigint
                END
          WHERE cv.customized_type::text = 'Project'::text AND cv.customized_id = p.id AND cf.type::text = 'ProjectCustomField'::text AND cf.name::text = 'Client'::text AND cv.value <> ''::text
         LIMIT 1) cli ON true
     LEFT JOIN LATERAL ( SELECT COALESCE(co.value, cv.value) AS value
           FROM custom_values cv
             JOIN custom_fields cf ON cf.id = cv.custom_field_id
             LEFT JOIN custom_options co ON co.id =
                CASE
                    WHEN cf.field_format::text = 'list'::text AND cv.value ~ '^[0-9]+$'::text THEN cv.value::bigint
                    ELSE NULL::bigint
                END
          WHERE cv.customized_type::text = 'Project'::text AND cv.customized_id = p.id AND cf.type::text = 'ProjectCustomField'::text AND cf.name::text = 'Country'::text AND cv.value <> ''::text
         LIMIT 1) cou ON true
     LEFT JOIN ( SELECT cl.project_id,
            sum(cl.component_value * COALESCE(r.rate_to_qar, 1::numeric)) AS contract_qar
           FROM payment_terms_contract_lines cl
             LEFT JOIN currency_rates r ON r.code::text = cl.currency::text
          GROUP BY cl.project_id) con ON con.project_id = p.id
     LEFT JOIN ( SELECT cl.project_id,
            sum(pay.value * COALESCE(r.rate_to_qar, 1::numeric)) FILTER (WHERE pay.invoiced) AS invoiced_qar,
            sum(pay.value * COALESCE(r.rate_to_qar, 1::numeric)) FILTER (WHERE pay.collected) AS collected_qar
           FROM payment_terms_payments pay
             JOIN payment_terms_contract_lines cl ON cl.id = pay.contract_line_id
             LEFT JOIN currency_rates r ON r.code::text = cl.currency::text
          WHERE NOT COALESCE(pay.cancelled, false)
          GROUP BY cl.project_id) pa ON pa.project_id = p.id
     LEFT JOIN ( SELECT o.project_id,
            sum(o.total_value * COALESCE(r.rate_to_qar, 1::numeric)) AS po_qar,
            count(*) AS po_count
           FROM vendor_management_purchase_orders o
             LEFT JOIN currency_rates r ON r.code::text = o.currency::text
          WHERE o.status::text <> 'cancelled'::text
          GROUP BY o.project_id) po ON po.project_id = p.id
  WHERE p.workspace_type::text = 'project'::text AND NOT p.templated;
    SQL
  end
end
