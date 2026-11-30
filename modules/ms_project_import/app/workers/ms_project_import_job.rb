class MsProjectImportJob < ApplicationJob
  queue_with_priority :above_normal

  def perform(ms_project_import:, user:)
    @ms_project_import = ms_project_import

    User.execute_as(user) do
      attachment = ms_project_import.attachments.first
      raise "No source file attached to this import" unless attachment

      parsed = MsProjectImport::ParseService.new(attachment.diskfile.path).call
      project = ms_project_import.project
      plan = plan_for(project, user, parsed)
      previous = previous_successful_import(plan)

      if previous || MsProjectImport::TaskLink.exists?(project_id: project.id, source_filename: plan)
        sync(project, user, parsed, previous, plan)
      else
        first_import(project, user, parsed, plan)
      end
    end
  rescue StandardError => e
    ms_project_import.update(error_message: e.message)
    upsert_status(status: :failure, message: e.message)
    raise e
  end

  def status_reference
    @ms_project_import
  end

  def updates_own_status?
    true
  end

  private

  attr_reader :ms_project_import

  # The plan this file belongs to: its own file name, or the name of the plan it is a new version of (the file was
  # saved or uploaded under another name).
  def plan_for(project, user, parsed)
    tasks = MsProjectImport::CreateWorkPackagesService.new(project:, user:, parsed:).tasks_in_file
    plan = MsProjectImport::PlanMatcher.new(project:, tasks:, filename: ms_project_import.original_filename,
                                      before_import_id: ms_project_import.id).call
    ms_project_import.update!(plan_key: plan)
    plan
  end

  # First time this plan is imported into the project: everything is created, as always.
  def first_import(project, user, parsed, plan)
    other_plans = MsProjectImport::TaskLink.where(project_id: project.id).where.not(source_filename: plan)
                                           .distinct.pluck(:source_filename)
    result = MsProjectImport::CreateWorkPackagesService.new(project:, user:, parsed:, source_filename: plan).call

    MsProjectImport::ProgressRebuild.call(project_ids: [project.id])
    MsProjectImport::StatusSync.call(project_ids: [project.id])

    summary = I18n.t("ms_project_import.success", tasks: result[:tasks_created], relations: result[:relations_created])
    if other_plans.any?
      summary += " " + I18n.t("ms_project_import.separate_plan", names: other_plans.join(", "))
    end
    ms_project_import.update!(tasks_created_count: result[:tasks_created], relations_created_count: result[:relations_created],
                              sync_summary: other_plans.any? ? summary : nil)
    upsert_status(status: :success, message: summary)
  end

  # The same plan again (under the same file name or another): compare it with the earlier version and apply only the
  # differences.
  def sync(project, user, parsed, previous, plan)
    previous_parsed = previous_file_parsed(previous)
    result = MsProjectImport::SyncWorkPackagesService.new(
      project:, user:, parsed:, previous_parsed:, source_filename: plan
    ).call

    MsProjectImport::ProgressRebuild.call(project_ids: [project.id])
    MsProjectImport::StatusSync.call(work_package_ids: with_ancestors(result.changed_ids)) if result.changed_ids.any?

    summary = I18n.t("ms_project_import.sync_success", added: result.added, updated: result.updated, removed: result.removed,
                                                       relations_added: result.relations_added, relations_removed: result.relations_removed)
    if result.kept.any?
      summary += " " + I18n.t("ms_project_import.sync_kept", count: result.kept.size,
                                                             names: result.kept.first(5).join(", "))
    end
    if plan != ms_project_import.original_filename
      summary += " " + I18n.t("ms_project_import.sync_matched", plan:)
    end
    ms_project_import.update!(tasks_created_count: result.added, relations_created_count: result.relations_added,
                              sync_summary: summary)
    upsert_status(status: :success, message: summary)
  end

  def previous_successful_import(plan)
    MsProjectImport::Import.where(project_id: ms_project_import.project_id)
                           .where("COALESCE(plan_key, original_filename) = ?", plan)
                           .where("id < ?", ms_project_import.id).order(id: :desc)
                           .detect do |import|
      import.job_status&.status == "success" && import.attachments.any?
    end
  end

  def previous_file_parsed(previous)
    return nil unless previous

    path = previous.attachments.first&.diskfile&.path
    path && File.exist?(path) ? MsProjectImport::ParseService.new(path).call : nil
  end

  def with_ancestors(ids)
    (ids + WorkPackageHierarchy.where(descendant_id: ids).where("generations > 0").pluck(:ancestor_id)).uniq
  end
end
