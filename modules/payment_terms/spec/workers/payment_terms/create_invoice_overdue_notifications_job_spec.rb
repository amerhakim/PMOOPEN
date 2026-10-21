require "spec_helper"

RSpec.describe PaymentTerms::CreateInvoiceOverdueNotificationsJob do
  let(:manager_role) { create(:project_role, name: "Project Manager", permissions: %i[view_payment_terms]) }
  let(:reader_role) { create(:project_role, name: "Reader", permissions: %i[view_payment_terms edit_payment_terms]) }
  let(:manager) { create(:user) }
  let(:other_user) { create(:user) }
  let(:project) do
    create(:project, enabled_module_names: %w[payment_terms]).tap do |p|
      create(:member, project: p, user: manager, roles: [manager_role])
      create(:member, project: p, user: other_user, roles: [reader_role])
    end
  end
  let(:line) { PaymentTerms::ContractLine.create!(project:, name: "Implementation", component_value: 1000) }

  def create_payment(**attrs)
    PaymentTerms::Payment.create!({ contract_line: line, description: "Payment", percent: 50, invoiced: false }.merge(attrs))
  end

  def notices = Notification.where(resource_type: "ModuleNotice")

  it "puts an overdue, uninvoiced payment in the bell of the project's Project Manager" do
    payment = create_payment(expected_invoice_date: Date.current - 5)

    expect { described_class.perform_now }.to change { notices.count }.from(0).to(1)

    notification = notices.first
    expect(notification.recipient).to eq(manager)
    expect(notification.reason).to eq("subscribed")
    notice = notification.resource
    expect([notice.kind, notice.subject_id, notice.project_id]).to eq(["payment_terms_invoice_overdue", payment.id, project.id])
    expect(notice.url).to eq("/projects/#{project.identifier}/payment_terms")
  end

  it "does not tell someone who only holds another role, even with edit_payment_terms" do
    create_payment(expected_invoice_date: Date.current - 5)
    described_class.perform_now

    expect(notices.where(recipient: other_user)).not_to exist
  end

  it "does not tell a manager who switched the notification off" do
    create_payment(expected_invoice_date: Date.current - 5)
    NotificationSetting.where(user: manager).update_all(payment_terms_invoice_overdue: false)

    expect { described_class.perform_now }.not_to change { notices.count }
  end

  it "does not notify for a payment that is not yet due, or is already invoiced" do
    create_payment(expected_invoice_date: Date.current + 5)
    create_payment(expected_invoice_date: Date.current - 5, invoiced: true, collected: true)

    expect { described_class.perform_now }.not_to change(Notification, :count)
  end

  it "tells about an invoice whose expected collection date has passed, once" do
    payment = create_payment(expected_invoice_date: Date.current - 20, invoiced: true, collected: false,
                             expected_collection_date: Date.current - 2)

    described_class.perform_now
    expect { described_class.perform_now }.not_to change(Notification, :count)

    expect(ModuleNotice.where(kind: "payment_terms_collection_overdue").pluck(:subject_id)).to eq([payment.id])
  end

  it "does not send any e-mail for these notifications" do
    create_payment(expected_invoice_date: Date.current - 5)

    described_class.perform_now

    expect(notices.pluck(:mail_alert_sent, :mail_reminder_sent)).to eq([[true, true]])
  end
end
