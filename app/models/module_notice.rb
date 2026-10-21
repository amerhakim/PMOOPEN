# What an in-app notification of a custom module is about: its text, the page to open and the project. The
# notification (Notification, resource: a ModuleNotice) is what lands in a person's bell; this record carries
# what the bell shows. Created by the daily jobs of the modules through ModuleNotices::Deliver.
class ModuleNotice < ApplicationRecord
  # kind => the notification setting that switches it on or off, and the permission needed to see it
  KINDS = {
    "payment_terms_invoice_overdue" => { setting: :payment_terms_invoice_overdue, permission: :view_payment_terms },
    "payment_terms_collection_overdue" => { setting: :payment_terms_collection_overdue, permission: :view_payment_terms },
    "payment_terms_project_archived" => { setting: :payment_terms_project_archived, permission: :view_payment_terms, any_member: true },
    "vendor_invoice_due" => { setting: :vendor_invoice_due, permission: :view_vendor_management },
    "vendor_invoice_overdue" => { setting: :vendor_invoice_due, permission: :view_vendor_management },
    "vendor_po_payment_due" => { setting: :vendor_po_payment_due, permission: :view_vendor_management }
  }.freeze

  belongs_to :project
  has_many :notifications, as: :resource, dependent: :delete_all

  validates :kind, inclusion: { in: KINDS.keys }
  validates :title, :url, presence: true

  # the notices a user may see: the module of the kind must be enabled in the project and the user must be allowed to view it
  scope :visible_to, lambda { |user|
    members_only, others = KINDS.partition { |_, v| v[:any_member] }
    by_permission = others.group_by { |_, v| v[:permission] }.map do |permission, kinds|
      where(kind: kinds.map(&:first), project_id: Project.allowed_to(user, permission).select(:id))
    end
    by_membership = where(kind: members_only.map(&:first), project_id: Member.where(user_id: user.id).select(:project_id))
    (by_permission + [by_membership]).reduce(:or)
  }

  def reason_text
    I18n.t("module_notices.kinds.#{kind}", default: kind.humanize)
  end
end
