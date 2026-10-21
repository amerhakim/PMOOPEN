module MsProjectImport
  class Engine < ::Rails::Engine
    include OpenProject::Plugins::ActsAsOpEngine

    register "ms_project_import",
             author_url: "https://www.openproject.org",
             bundled: true do
      project_module :ms_project_import do
        permission :import_ms_project,
                   { ms_project_imports: %i[new create show] },
                   permissible_on: :project
      end

      menu :project_menu,
           :ms_project_import,
           { controller: "/ms_project_imports", action: "new" },
           if: ->(project) { project.module_enabled?(:ms_project_import) },
           after: :work_packages,
           caption: :label_ms_project_import,
           icon: "upload"
    end

    config.to_prepare do
      WorkPackage.include(WorkPackages::StatusFromProgress)

      # New projects get the import module by default (the same guard as in PaymentTerms::Engine: this block also runs
      # while the image is built, against a stub database)
      begin
        current = Array(Setting.default_projects_modules)
        Setting.default_projects_modules = current + ["ms_project_import"] unless current.include?("ms_project_import")
      rescue StandardError
        nil
      end
    end

    # Daily safety net for the MS Project style % complete figures
    config.after_initialize do
      Rails.application.config.good_job.cron.merge!(
        "MsProjectImport::ProgressRebuildJob": {
          cron: "20 5 * * *",
          class: "MsProjectImport::ProgressRebuildJob"
        }
      )
    end
  end
end
