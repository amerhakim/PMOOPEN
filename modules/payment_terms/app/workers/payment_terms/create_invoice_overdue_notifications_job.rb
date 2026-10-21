module PaymentTerms
  # Daily check of the invoices of a project: an expected invoice date that has passed without the payment being
  # invoiced, and an invoice whose expected collection date has passed without being collected. Each one puts an
  # in-app notification (the bell) in front of the project's managers, once per payment and kind.
  # Scheduled from the module's engine (cron, 06:00).
  class CreateInvoiceOverdueNotificationsJob < ApplicationJob
    queue_with_priority :notification

    # Recipients are resolved by these NAMED roles, not by the edit_payment_terms permission grant itself, so
    # this stays scoped to project leadership even if the permission is later granted to another role.
    MANAGER_ROLE_NAMES = ["Project Manager", "Program Manager"].freeze

    def perform
      overdue_invoices.find_each do |payment|
        notify(payment, "payment_terms_invoice_overdue", "Invoice overdue", payment.expected_invoice_date)
      end
      overdue_collections.find_each do |payment|
        notify(payment, "payment_terms_collection_overdue", "Collection overdue", payment.expected_collection_date)
      end
    end

    # Project/Program Managers of the project who have the invoice-overdue notification on (also used by ArchiveSettledProjectsJob)
    def self.recipients_for(project)
      recipients(project, :payment_terms_invoice_overdue)
    end

    def self.recipients(project, setting, permission: :view_payment_terms)
      ModuleNotices::Recipients.for(project, setting:, roles: MANAGER_ROLE_NAMES, permission:)
    end

    private

    # `..Date.current` is inclusive of today, so a payment due TODAY notifies at once
    def overdue_invoices
      live_payments.where(invoiced: false).where.not(expected_invoice_date: nil).where(expected_invoice_date: ..Date.current)
    end

    def overdue_collections
      live_payments.where(invoiced: true,
                          collected: false).where.not(expected_collection_date: nil).where(expected_collection_date: ..Date.current)
    end

    def live_payments
      PaymentTerms::Payment.live.joins(contract_line: :project).where(projects: { active: true })
    end

    def notify(payment, kind, label, due_on)
      project = payment.project
      return unless project

      ModuleNotices::Deliver.call(
        kind:, subject: payment, project:, due_on:,
        title: "#{label}: #{payment.description.to_s.squish.presence || 'payment'} (#{payment.contract_line&.name})",
        url: "/projects/#{project.identifier}/payment_terms",
        recipients: self.class.recipients(project, ModuleNotice::KINDS.fetch(kind)[:setting])
      )
    end
  end
end
