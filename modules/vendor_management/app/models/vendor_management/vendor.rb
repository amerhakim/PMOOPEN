module VendorManagement
  # Company-wide vendor directory (REQ-VEN-01/02/04) -- NOT scoped to a
  # project. A vendor gets linked to individual projects only indirectly,
  # through the Purchase Orders raised against it (a later phase), which
  # is why this model carries no project_id at all.
  class Vendor < ApplicationRecord
    self.table_name = "vendor_management_vendors"

    CATEGORIES = ["Hardware", "Software", "Managed Services", "Consulting", "Outsourcing"].freeze
    STATUSES = %w[active inactive].freeze
    # older or looser spellings (an Excel import, vendors saved before the list changed)
    CATEGORY_ALIASES = {
      "service" => "Managed Services", "services" => "Managed Services", "managed service" => "Managed Services",
      "manage services" => "Managed Services", "manage service" => "Managed Services",
      "out sourcing" => "Outsourcing", "out-sourcing" => "Outsourcing"
    }.freeze

    def self.normalize_category(value)
      text = value.to_s.strip
      CATEGORIES.find { |c| c.casecmp?(text) } || CATEGORY_ALIASES[text.downcase]
    end

    has_many :vendor_categories,
             class_name: "VendorManagement::VendorCategory",
             dependent: :destroy,
             inverse_of: :vendor

    before_validation { self.country = country.to_s.strip.presence }

    # a vendor that purchase orders were raised against stays (the orders keep pointing at it)
    has_many :purchase_orders,
             class_name: "VendorManagement::PurchaseOrder",
             inverse_of: :vendor
    before_destroy { throw :abort if purchase_orders.exists? }

    validates :name, presence: true

    # Adds, to every vendor, what its purchase orders add up to: how many there are and their value
    # in Qatari riyals (see PurchaseOrder::QAR_RATES), counting only the projects given. Also
    # exposes the categories as one sortable text. Used by the Vendors list.
    scope :with_po_stats, lambda { |projects|
      stats = PurchaseOrder.where(project_id: projects.select(:id)).group(:vendor_id)
                           .select("vendor_id, COUNT(*) AS po_count, SUM(#{PurchaseOrder.qar_value_sql}) AS total_qar")
      joins("LEFT JOIN (#{stats.to_sql}) po_stats ON po_stats.vendor_id = #{table_name}.id")
        .select("#{table_name}.*, COALESCE(po_stats.po_count, 0) AS po_count, COALESCE(po_stats.total_qar, 0) AS total_qar, " + "(SELECT string_agg(vc.category, ', ' ORDER BY vc.category) FROM vendor_management_vendor_categories vc " + "WHERE vc.vendor_id = #{table_name}.id) AS category_text")
    }
    validates :status, inclusion: { in: STATUSES }

    def category_list
      vendor_categories.pluck(:category)
    end

    def category_list=(values)
      selected = Array(values).filter_map { |v| self.class.normalize_category(v) }.uniq
      self.vendor_categories = selected.map { |c| VendorCategory.new(category: c) }
    end
  end
end
