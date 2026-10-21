module VendorManagement
  module Vendors
    # Mirrors core's own Statuses::RowComponent -- one <tr>, one method per
    # column name, `button_links` for the trailing actions cell.
    class RowComponent < ::RowComponent
      def vendor
        model
      end

      def name
        link_to vendor.name, edit_vendor_management_vendor_path(vendor)
      end

      def category
        vendor.vendor_categories.map(&:category).sort.join(", ")
      end

      # How many purchase orders the vendor has; opens the Purchase Orders list showing only those
      def po_count
        count = vendor.po_count.to_i
        return count.to_s if count.zero?

        link_to count, helpers.vendor_management_purchase_orders_overview_path(q: { vendor_id: vendor.id }),
                title: I18n.t("vendor_management.index.show_vendor_pos", vendor: vendor.name)
      end

      # Everything the vendor's purchase orders add up to, converted to Qatari riyals
      def total_qar
        helpers.number_to_currency(vendor.total_qar.to_f, unit: "QAR ", format: "%u%n")
      end

      delegate :country, to: :vendor

      delegate :contact_name, to: :vendor

      delegate :contact_email, to: :vendor

      delegate :contact_phone, to: :vendor

      def status
        vendor.status.humanize
      end

      def button_links
        return [] unless table.can_edit

        table.can_delete ? [edit_link, delete_link] : [edit_link]
      end

      def edit_link
        render(Primer::Beta::Button.new(tag: :a, href: edit_vendor_management_vendor_path(vendor), size: :small, mr: 1)) { I18n.t(:button_edit) }
      end

      # submits the delete form that the table draws outside of its bulk-delete form (forms cannot be nested)
      def delete_link
        render(Primer::Beta::Button.new(type: :submit, form: "vendor-delete-#{vendor.id}", scheme: :danger, size: :small)) { I18n.t(:button_delete) }
      end
    end
  end
end
