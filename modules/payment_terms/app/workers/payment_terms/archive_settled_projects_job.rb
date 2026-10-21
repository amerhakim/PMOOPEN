module PaymentTerms
  # Daily: a project that is Finished and whose every live (not cancelled)
  # payment has been collected is archived automatically, and its
  # Project/Program Managers are told. Archiving takes it off the
  # dashboard cards and the live Project Invoices report; it stays
  # reversible (Unarchive) and its totals are still counted.
  class ArchiveSettledProjectsJob < ApplicationJob
    queue_with_priority :notification

    def perform
      settled_projects.each do |project|
        result = Projects::ArchiveService.new(user: User.system, model: project).call
        notify_managers(project) if result.success?
      end
    end

    private

    def settled_projects
      with_payments = PaymentTerms::ContractLine.select(:project_id).distinct

      Project.where(active: true, status_code: Project.status_codes[:finished], id: with_payments)
             .select { |project| settled?(project) && project.active_subprojects.none? }
    end

    def settled?(project)
      live = PaymentTerms::Payment.live.joins(:contract_line).where(payment_terms_contract_lines: { project_id: project.id })
      live.exists? && !live.where(collected: false).exists?
    end

    # An in-app notification (the bell) for the project's Project/Program Managers, once per project
    def notify_managers(project)
      ModuleNotices::Deliver.call(
        kind: "payment_terms_project_archived", subject: project, project:,
        title: "Project archived: #{project.name} (finished, every payment collected)",
        url: "/my/payment_terms/archived",
        recipients: CreateInvoiceOverdueNotificationsJob.recipients(project, :payment_terms_project_archived, permission: nil)
      )
    end
  end
end
