module VendorManagement
  module PurchaseOrdersOverview
    class RowComponent < ::RowComponent
      def purchase_order
        model
      end

      # running number on the page (continues over the pages of a long list)
      def sn
        rows = table.rows
        (rows.respond_to?(:offset) ? rows.offset.to_i : 0) + rows.to_a.index(purchase_order).to_i + 1
      end

      def po_number
        link_to purchase_order.po_number,
                helpers.projects_edit_vendor_management_purchase_order_path(purchase_order.project, purchase_order)
      end

      def project
        project = purchase_order.project
        link = link_to(project.name, helpers.project_overview_path(project))
        return link if project.active?

        safe_join([link, " ", content_tag(:span, t("vendor_management.purchase_orders_overview.archived_label"),
                                          style: "background:#F6F8FA; color:#57606A; padding:1px 7px; border-radius:10px; " \
                                                 "font-size:11px; font-weight:600; white-space:nowrap;")])
      end

      def vendor
        purchase_order.vendor&.name
      end

      def issue_date
        purchase_order.issue_date&.strftime("%d-%b-%Y")
      end

      def total_value
        money(purchase_order.total_value)
      end

      # what has been paid to the vendor so far, and what is left of the PO's value
      def total_paid
        money(purchase_order.total_paid)
      end

      def remaining_in_po
        left = purchase_order.remaining_in_po.to_f
        text = money(left)
        if left.negative?
          content_tag(:span, text, style: "color:#c62828; font-weight:600;",
                                   title: I18n.t("vendor_management.purchase_orders_overview.overpaid"))
        else
          text
        end
      end

      def status
        purchase_order.status.humanize
      end

      def delivery_status_qds
        badge(purchase_order.delivery_status_qds)
      end

      def delivery_status_customer
        badge(purchase_order.delivery_status_customer)
      end

      def payment_status
        badge(purchase_order.payment_status)
      end

      def button_links
        []
      end

      private

      def money(amount)
        helpers.number_to_currency(amount.to_f, unit: "#{purchase_order.currency} ", format: "%u%n")
      end

      def badge(status)
        bg, fg = VendorManagement::PurchaseOrders::RowComponent::BADGE_COLORS.fetch(status, %w[#F6F8FA #57606A])
        content_tag(:span, VendorManagement::PurchaseOrder.status_label(status),
                    style: "background:#{bg}; color:#{fg}; padding:2px 8px; border-radius:10px; " \
                           "font-size:12px; font-weight:600; white-space:nowrap;")
      end
    end
  end
end
