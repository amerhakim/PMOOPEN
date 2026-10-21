module VendorManagement
  # Daily check of what the project owes its vendors: a vendor invoice that is due within three days or already
  # overdue and not paid in full, and an installment of a PO's payment schedule that is due within three days or
  # past due and not covered by the payments made so far. Each puts an in-app notification (the bell) in front of
  # the project's managers and procurement managers, once per invoice/installment. Scheduled from the engine (06:10).
  class CreateDueNotificationsJob < ApplicationJob
    queue_with_priority :notification

    ROLE_NAMES = ["Project Manager", "Program Manager", "Procurement Manager"].freeze
    WARN_DAYS = 3

    def perform
      invoices_to_notify.each { |invoice| notify_invoice(invoice) }
      installments_to_notify.each { |installment, po| notify_installment(installment, po) }
    end

    private

    def invoices_to_notify
      PoInvoice.with_figures
               .joins(purchase_order: :project)
               .includes(purchase_order: %i[project vendor])
               .where(projects: { active: true })
               .where.not(amount: nil).where.not(due_date: nil)
               .where(due_date: ..(Date.current + WARN_DAYS))
               .select do |invoice|
        invoice.balance.to_f.positive? && !%w[cancelled
                                              closed].include?(invoice.purchase_order.status.to_s)
      end
    end

    def notify_invoice(invoice)
      po = invoice.purchase_order
      overdue = invoice.due_date < Date.current
      deliver(po.project, kind: overdue ? "vendor_invoice_overdue" : "vendor_invoice_due", subject: invoice, due_on: invoice.due_date,
                          title: "Vendor invoice #{overdue ? 'overdue' : 'due'}: #{invoice.invoice_no} · #{po.po_number} (#{po.vendor&.name}) · balance #{format('%.2f', invoice.balance)} #{po.currency}",
                          url: "/projects/#{po.project.identifier}/vendor_management/purchase_orders/#{po.id}/edit#po-invoices")
    end

    # [[installment, po], ...] whose line is not yet covered by what has been paid (the schedule is paid off in order)
    def installments_to_notify
      pos = PurchaseOrder.without_blobs.joins(:project).includes(:project, :vendor, :po_installments)
                         .where(projects: { active: true }).where.not(status: %w[cancelled closed])
      pos.flat_map do |po|
        paid = po.total_paid.to_f
        running = 0.0
        po.po_installments.sort_by { |i| [i.due_on || Date.new(9999), i.id] }.filter_map do |installment|
          running += installment.amount.to_f
          next if installment.amount.to_f <= 0 || installment.due_on.nil? || paid >= running - 0.01 || installment.due_on > Date.current + WARN_DAYS

          [installment, po]
        end
      end
    end

    def notify_installment(installment, po)
      deliver(po.project, kind: "vendor_po_payment_due", subject: installment, due_on: installment.due_on,
                          title: "Payment due to #{po.vendor&.name}: #{installment.description.to_s.squish.presence || 'installment'} · #{format('%.2f', installment.amount)} #{po.currency} · #{po.po_number}",
                          url: "/projects/#{po.project.identifier}/vendor_management/purchase_orders/#{po.id}/edit#po-schedule")
    end

    def deliver(project, kind:, subject:, due_on:, title:, url:)
      setting = ModuleNotice::KINDS.fetch(kind)[:setting]
      recipients = ModuleNotices::Recipients.for(project, setting:, roles: ROLE_NAMES, permission: :view_vendor_management)
      ModuleNotices::Deliver.call(kind:, subject:, project:, due_on:, title:, url:, recipients:)
    end
  end
end
