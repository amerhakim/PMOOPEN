class MsProjectImportJob < ApplicationJob
  queue_with_priority :above_normal

  def perform(ms_project_import:, user:)
    @ms_project_import = ms_project_import

    User.execute_as(user) do
      attachment = ms_project_import.attachments.first
      raise "No source file attached to this import" unless attachment

      parsed = MsProjectImport::ParseService.new(attachment.diskfile.path).call
      project = ms_project_import.project
      previous = previous_successful_import

      if previous || MsProjectImport::TaskLink.exists?(project_id: project.id,
                                                       source_filename: ms_project_import.original_filename)
        sync(project, user, parsed, previous)
      else
        first_import(project, user, parsed)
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

  # First time this file name is imported into the project: everything is created, as always.
  def first_import(project, user, parsed)
    result = MsProjectImport::CreateWorkPackagesService.new(
      project:, user:, parsed:, source_filename: ms_project_import.original_filename
    ).call

    MsProjectImport::ProgressRebuild.call(project_ids: [project.id])
    MsProjectImport::StatusSync.call(project_ids: [project.id])

    ms_project_import.update!(tasks_created_count: result[:tasks_created], relations_created_count: result[:relations_created])
    upsert_status(status: :success,
                  message: I18n.t("ms_project_import.success", tasks: result[:tasks_created],
                                                               relations: result[:relations_created]))
  end

  # The same file name again: compare it with the earlier version and apply only the differences.
  def sync(project, user, parsed, previous)
    previous_parsed = previous_file_parsed(previous)
    result = MsProjectImport::SyncWorkPackagesService.new(
      project:, user:, parsed:, previous_parsed:, source_filename: ms_project_import.original_filename
    ).call

    MsProjectImport::ProgressRebuild.call(project_ids: [project.id])
    MsProjectImport::StatusSync.call(work_package_ids: with_ancestors(result.changed_ids)) if result.changed_ids.any?

    summary = I18n.t("ms_project_import.sync_success", added: result.added, updated: result.updated, removed: result.removed,
                                                       relations_added: result.relations_added, relations_removed: result.relations_removed)
    if result.kept.any?
      summary += " " + I18n.t("ms_project_import.sync_kept", count: result.kept.size,
                                                             names: result.kept.first(5).join(", "))
    end
    ms_project_import.update!(tasks_created_count: result.added, relations_created_count: result.relations_added,
                              sync_summary: summary)
    upsert_status(status: :success, message: summary)
  end

  def previous_successful_import
    MsProjectImport::Import.where(project_id: ms_project_import.project_id, original_filename: ms_project_import.original_filename)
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
