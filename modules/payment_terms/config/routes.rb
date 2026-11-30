Rails.application.routes.draw do
  scope "projects/:project_id", as: "projects" do
    get    "pmo_dashboard",                             to: "pmo_dashboard#show", as: "pmo_dashboard"

    get    "project_dates",                             to: "project_dates#show",   as: "project_dates"
    patch  "project_dates",                             to: "project_dates#update", as: "project_dates_update"

    get    "payment_terms",                             to: "payment_terms#index", as: "payment_terms"

    get    "payment_terms/import/new",                  to: "payment_terms#import_new",       as: "new_import_payment_terms"
    get    "payment_terms/import/sample",               to: "payment_terms#import_sample",    as: "import_sample_payment_terms"
    post   "payment_terms/import",                      to: "payment_terms#import_create",    as: "import_payment_terms"

    get    "payment_terms/lines/new",                   to: "payment_terms#new_line",        as: "new_payment_terms_line"
    post   "payment_terms/lines",                       to: "payment_terms#create_line",     as: "payment_terms_lines"
    get    "payment_terms/lines/:line_id/edit",         to: "payment_terms#edit_line",        as: "edit_payment_terms_line"
    patch  "payment_terms/lines/:line_id",              to: "payment_terms#update_line",      as: "payment_terms_line"
    delete "payment_terms/lines/:line_id",              to: "payment_terms#destroy_line", as: "destroy_payment_terms_line"

    get    "payment_terms/lines/:line_id/payments/new", to: "payment_terms#new_payment",      as: "new_payment_terms_payment"
    post   "payment_terms/lines/:line_id/payments",     to: "payment_terms#create_payment",   as: "payment_terms_payments"
    get    "payment_terms/payments/:id/edit",           to: "payment_terms#edit_payment",     as: "edit_payment_terms_payment"
    patch  "payment_terms/payments/:id",                to: "payment_terms#update_payment",   as: "payment_terms_payment"
    delete "payment_terms/payments/:id",                to: "payment_terms#destroy_payment", as: "destroy_payment_terms_payment"
    post   "payment_terms/lines/:line_id/payments/bulk_destroy", to: "payment_terms#bulk_destroy_payments",
                                                                 as: "bulk_destroy_payment_terms_payments"
  end

  get "my/payment_terms", to: "payment_terms#my_projects", as: "my_payment_terms"
  get "my/payment_terms/export", to: "payment_terms#export_my_projects", as: "export_my_payment_terms"
  get "my/payment_terms/analytics", to: "payment_terms#analytics", as: "payment_terms_analytics"
  get "my/payment_terms/archived", to: "payment_terms#archived", as: "payment_terms_archived"
  get "my/payment_terms/completed", to: "payment_terms#completed", as: "payment_terms_completed"
  get "my/high_level_status",           to: "high_level_status#index",     as: "high_level_status"
  get "my/high_level_status/active",    to: "high_level_status#active",    as: "high_level_status_active"
  get "my/high_level_status/archived",  to: "high_level_status#archived",  as: "high_level_status_archived"
  get "my/high_level_status/completed", to: "high_level_status#completed", as: "high_level_status_completed"
  get "my/high_level_status/export",    to: "high_level_status#export",    as: "export_high_level_status"
  get "portfolio_dashboard",        to: "portfolio_dashboard#show",   as: "portfolio_dashboard"
  get "portfolio_dashboard/data",   to: "portfolio_dashboard#data",   as: "portfolio_dashboard_data"
  get "portfolio_dashboard/export", to: "portfolio_dashboard#export", as: "portfolio_dashboard_export"

  get "my/pmo_dashboard", to: "pmo_dashboard#my_projects", as: "my_pmo_dashboard"
  get "my/pmo_dashboard/cards", to: "pmo_dashboard#cards", as: "my_pmo_dashboard_cards"

  # Grid widget endpoint (Turbo Frame source for the Angular widget
  # component) -- path matches PathHelperService#projectWidgetPath exactly,
  # same URL shape as the native modules/grids widgets (project_status,
  # description, ...) without needing to touch modules/grids itself.
  get "projects/:project_id/widgets/pmo_dashboard",
      to: "grids/widgets/pmo_dashboard#show",
      as: "pmo_dashboard_grid_widget"
end
