module PaymentTerms
  class Engine < ::Rails::Engine
    include OpenProject::Plugins::ActsAsOpEngine

    register "payment_terms",
             author_url: "https://www.openproject.org",
             bundled: true do
      project_module :payment_terms do
        # Deliberately separate from view_work_packages/edit_work_packages:
        # payment terms carry contract value and must stay invisible to
        # anyone who only has generic work-package access (Functional
        # Manager, Technical Team Member) -- see
        # db/migrate/*_set_payment_terms_role_permissions.rb for exactly
        # who gets these.
        permission :view_payment_terms,
                   {
                     payment_terms: %i[index my_projects analytics archived],
                     pmo_dashboard: %i[show my_projects cards],
                     "grids/widgets/pmo_dashboard": %i[show]
                   },
                   permissible_on: :project
        # Who sets the start and end of a project (and who may only see them). See
        # db/migrate/*_grant_project_dates_permissions.rb.
        permission :view_project_dates, { project_dates: %i[show] }, permissible_on: :project
        permission :edit_project_dates, { project_dates: %i[update] }, permissible_on: :project
        permission :edit_payment_terms,
                   { payment_terms: %i[
                     new_line create_line edit_line update_line destroy_line
                     new_payment create_payment edit_payment update_payment destroy_payment
                     bulk_destroy_payments import_new import_sample import_create
                   ] },
                   permissible_on: :project
      end

      menu :project_menu,
           :pmo_dashboard,
           { controller: "/pmo_dashboard", action: "show" },
           if: ->(project) { project.module_enabled?(:payment_terms) },
           after: :work_packages,
           caption: :label_pmo_dashboard,
           icon: "graph"

      menu :project_menu,
           :payment_terms,
           { controller: "/payment_terms", action: "index" },
           if: ->(project) { project.module_enabled?(:payment_terms) },
           after: :pmo_dashboard,
           caption: :label_payment_terms,
           icon: "credit-card"

      menu :project_menu,
           :project_dates,
           { controller: "/project_dates", action: "show" },
           if: ->(project) { project.module_enabled?(:payment_terms) },
           after: :payment_terms,
           caption: :label_project_dates,
           icon: "calendar"

      # Global sidebar entry (the one shown outside any project, right
      # under "Home") pointing at the cross-project carousel -- separate
      # from the per-project "PMO Dashboard" item above. `my_projects`
      # isn't project-scoped so there's no `view_payment_terms` project to
      # check here; it does its own per-row filtering (see
      # PmoDashboardController#my_projects), same as the sidebar's own
      # "My page"/"Portfolios" entries just gate on being logged in.
      menu :global_menu,
           :pmo_dashboard,
           { controller: "/pmo_dashboard", action: "my_projects" },
           caption: :label_pmo_dashboard,
           icon: "graph",
           after: :home,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      menu :global_menu,
           :portfolio_dashboard,
           { controller: "/portfolio_dashboard", action: "show" },
           caption: :label_portfolio_dashboard,
           icon: "graph",
           after: :pmo_dashboard,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      # The same three sections also need to be in the header's "Global
      # modules" (waffle) menu -- that dialog is built from the separate
      # :top_menu tree, not :global_menu (the sidebar), so without these the
      # waffle only lists core modules.
      menu :top_menu,
           :pmo_dashboard,
           { controller: "/pmo_dashboard", action: "my_projects" },
           context: :modules,
           caption: :label_pmo_dashboard,
           icon: "graph",
           before: :portfolios,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      menu :top_menu,
           :portfolio_dashboard,
           { controller: "/portfolio_dashboard", action: "show" },
           context: :modules,
           caption: :label_portfolio_dashboard,
           icon: "graph",
           after: :pmo_dashboard,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      menu :top_menu,
           :invoices,
           { controller: "/payment_terms", action: "my_projects" },
           context: :modules,
           caption: :label_invoices_menu,
           icon: "credit-card",
           after: :pmo_dashboard,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      # "Invoices" parent entry -- groups the two report/dashboard pages
      # below under one expandable sidebar item (same `parent:` nesting
      # core itself uses for e.g. "Users and permissions", see
      # config/initializers/menus.rb). Clicking the parent itself opens
      # Project Invoices, same as clicking "Users and permissions" opens
      # the Users list in core.
      menu :global_menu,
           :invoices,
           { controller: "/payment_terms", action: "my_projects" },
           caption: :label_invoices_menu,
           icon: "credit-card",
           after: :pmo_dashboard,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      # "High-Level Status": the PMO report of all projects, as four pages under one sidebar group (All, Active, Archived,
      # Completed). Clicking the group opens All. Who sees which rows is decided in HighLevelStatusQuery.
      menu :global_menu,
           :high_level_status,
           { controller: "/high_level_status", action: "index" },
           caption: :label_high_level_status,
           icon: "table",
           after: :invoices,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      menu :global_menu,
           :high_level_status_all,
           { controller: "/high_level_status", action: "index" },
           caption: :label_high_level_status_all,
           parent: :high_level_status,
           first: true,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      menu :global_menu,
           :high_level_status_active,
           { controller: "/high_level_status", action: "active" },
           caption: :label_high_level_status_active,
           parent: :high_level_status,
           after: :high_level_status_all,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      menu :global_menu,
           :high_level_status_archived,
           { controller: "/high_level_status", action: "archived" },
           caption: :label_high_level_status_archived,
           parent: :high_level_status,
           after: :high_level_status_active,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      menu :global_menu,
           :high_level_status_completed,
           { controller: "/high_level_status", action: "completed" },
           caption: :label_high_level_status_completed,
           parent: :high_level_status,
           after: :high_level_status_archived,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      menu :top_menu,
           :high_level_status,
           { controller: "/high_level_status", action: "index" },
           context: :modules,
           caption: :label_high_level_status,
           icon: "table",
           after: :invoices,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      # The pages under "Invoices", in this order: Invoice Analysis, All Project invoices, Completed Project invoices,
      # Archived Project invoices. Row-level visibility (own projects only, or every project for PMO Director/admin) is
      # enforced in PaymentTermsController itself, not by these menu items.
      menu :global_menu,
           :payment_terms_analytics,
           { controller: "/payment_terms", action: "analytics" },
           caption: :label_payment_terms_analytics,
           parent: :invoices,
           first: true,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      menu :global_menu,
           :payment_terms,
           { controller: "/payment_terms", action: "my_projects" },
           caption: :label_payment_terms_report,
           parent: :invoices,
           after: :payment_terms_analytics,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      menu :global_menu,
           :payment_terms_completed,
           { controller: "/payment_terms", action: "completed" },
           caption: :label_payment_terms_completed,
           parent: :invoices,
           after: :payment_terms,
           if: ->(_) { User.current.logged? || !Setting.login_required? }

      # Archived (closed) projects' payment history -- same table as the others, just for the archived projects.
      menu :global_menu,
           :payment_terms_archived,
           { controller: "/payment_terms", action: "archived" },
           caption: :label_payment_terms_archived,
           parent: :invoices,
           after: :payment_terms_completed,
           if: ->(_) { User.current.logged? || !Setting.login_required? }
    end

    config.to_prepare do
      WorkPackage.include(WorkPackages::PaymentMilestoneSync)
      WorkPackage.include(WorkPackages::DurationBasedEstimatedHours)

      # the "Project Manager" field of a project and the Project/Program Manager roles stay in step, both ways
      ::MemberRole.prepend(PaymentTerms::ManagerField::MemberRolePatch)
      ::Projects::ManageMembershipsFromCustomFieldsService.prepend(PaymentTerms::ManagerField::MembershipsServicePatch)

      # Makes "pmo_dashboard" a selectable identifier in the project
      # Overview/Dashboard grid's "+ Add widget" list -- the actual
      # authoritative registry consulted by the API schema
      # (GridSchemaRepresenter#assignable_widgets) is
      # Grids::Configuration's @widget_register, populated via
      # register_widget; the class-level `widgets "a", "b", ...` DSL in
      # Grids::Configuration::Registration subclasses is just one way to
      # feed it at boot, calling this same method directly works from any
      # engine without subclassing or editing modules/grids or
      # modules/overviews. Gated behind view_payment_terms so it can't even
      # be added to a dashboard by someone who couldn't see its content
      # anyway.
      Grids::Configuration.register_widget("pmo_dashboard", "Grids::Overview")
      Overviews::GridRegistration.widget_strategy("pmo_dashboard") do
        allowed ->(user, project) { user.allowed_in_project?(:view_payment_terms, project) }
      end

      # New projects don't otherwise pick up a bundled module automatically
      # -- see the identical guard in RaidLog::Engine for why this needs a
      # rescue: this block also runs during asset precompilation at image
      # build time, which boots Rails against a stub "nulldb" with no real
      # database, where Setting.default_projects_modules returns nil
      # rather than an empty array.
      begin
        current = Array(Setting.default_projects_modules)
        Setting.default_projects_modules = current + ["payment_terms"] unless current.include?("payment_terms")
      rescue StandardError
        nil
      end
    end

    # Daily check for payments past their expected_invoice_date that
    # haven't been marked invoiced yet -- registered from here (not
    # config/initializers/cronjobs.rb, a core file) since
    # Rails.application.config.good_job.cron is a plain accumulating Rails
    # config any initializer can merge into, matching the SAME
    # after_initialize timing core's own cronjobs.rb uses. See
    # openproject_notification_system memory for the full design.
    config.after_initialize do
      Rails.application.config.good_job.cron.merge!(
        "PaymentTerms::CreateInvoiceOverdueNotificationsJob": {
          cron: "0 6 * * *",
          class: "PaymentTerms::CreateInvoiceOverdueNotificationsJob"
        },
        "PaymentTerms::ArchiveSettledProjectsJob": {
          cron: "30 6 * * *",
          class: "PaymentTerms::ArchiveSettledProjectsJob"
        }
      )
    end
  end
end
