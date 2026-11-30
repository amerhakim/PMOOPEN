module VendorManagement
  module PurchaseOrdersOverview
    # Cross-project variant of VendorManagement::PurchaseOrders::TableComponent,
    # used only by the global Purchase Orders overview page. Lives in its
    # own namespace (not VendorManagement::PurchaseOrders) because
    # ::TableComponent#row_class resolves the row class as
    # "#{name.deconstantize}::RowComponent" -- sharing a namespace with
    # the real per-project TableComponent/RowComponent pair would have
    # silently picked up THEIR RowComponent instead of this one's.
    #
    # No checkboxes/bulk-delete and no row-action icons here (that stays
    # on the real per-project list) -- this table's only job is browse +
    # link into the real per-project workspace, not duplicate CRUD.
    class TableComponent < ::TableComponent
      options :filters
      columns :sn, :po_number, :project, :vendor, :issue_date, :total_value, :total_paid, :remaining_in_po,
              :delivery_status_qds, :delivery_status_customer, :payment_status, :status
      sortable_columns :po_number, :project, :vendor, :issue_date, :total_value, :total_paid, :remaining_in_po,
                       :delivery_status_qds, :delivery_status_customer, :payment_status, :status

      def initial_sort
        %i[po_number asc]
      end

      # the list joins the project and the vendor, so the columns are spelled out with their tables
      PAYMENT_STATUS_ORDER = "CASE WHEN vendor_management_purchase_orders.total_paid = 0 THEN 0 " + "WHEN vendor_management_purchase_orders.remaining_in_po <= 0 THEN 2 ELSE 1 END"

      def initial_sort_correlation
        ["vendor_management_purchase_orders.po_number", "asc"]
      end

      def sortable_columns_correlation
        own = %w[po_number issue_date delivery_status_qds delivery_status_customer status]
        # amounts are in different currencies, so they are put in order by what they are worth in QAR
        amounts = %w[total_value total_paid remaining_in_po].to_h do |c|
          [c,
           VendorManagement::PurchaseOrder.qar_value_sql("vendor_management_purchase_orders.#{c}",
                                                         "vendor_management_purchase_orders.currency")]
        end
        own.to_h { |c| [c, "vendor_management_purchase_orders.#{c}"] }
           .merge(amounts)
           .merge("project" => "projects.name", "vendor" => "vendor_management_vendors.name", "payment_status" => PAYMENT_STATUS_ORDER)
           .with_indifferent_access
      end

      # the sort names come only from sortable_columns_correlation above (never from the request),
      # so the payment status CASE expression may be handed over as raw SQL
      def sort_collection(query, sort_clause)
        query.reorder(Arel.sql(sort_clause)).order(Arel.sql(initial_order))
      end

      def container_class
        "vm-white-head vm-center-head vm-fit"
      end

      # the filter row under the titles looks like the one on the Payment Terms page: a funnel button,
      # then one small control per column
      CELL_STYLE = "background-color: var(--bgColor-muted, #f6f8fa); border-bottom: 1px solid var(--borderColor-default, #d0d7de); " \
                   "padding: 4px 6px; vertical-align: middle;"
      CONTROL_STYLE = "width:100%; height:28px; font-size:12px; border:1px solid var(--borderColor-default, #d0d7de); border-radius:6px; padding:0 6px;"

      def filter_active?
        filters.to_h.values.any?(&:present?)
      end

      def select_filter(name, choices, selected)
        helpers.content_tag(:select, helpers.options_for_select([[I18n.t("vendor_management.po_filters.all"), ""]] + choices, selected),
                            name: "q[#{name}]", "aria-label": I18n.t("vendor_management.po_overview_columns.#{name.to_s.sub(/_id\z/, '')}", default: name.to_s),
                            style: CONTROL_STYLE)
      end

      def text_filter(name, placeholder = nil)
        render(Primer::Alpha::TextField.new(name: "q[#{name}]", label: I18n.t("vendor_management.po_overview_columns.#{name}", default: name.to_s),
                                            visually_hide_label: true, value: filters[name], placeholder: placeholder || I18n.t("vendor_management.po_filters.search_placeholder"),
                                            full_width: true, size: :small))
      end

      def month_filter(name)
        helpers.tag.input(type: "month", name: "q[#{name}]", value: filters[name], style: CONTROL_STYLE.sub("font-size:12px", "font-size:11px"),
                          "aria-label": I18n.t("vendor_management.po_overview_columns.issue_date"))
      end

      def status_choices(list)
        list.map { |v| [VendorManagement::PurchaseOrder.status_label(v), v] }
      end

      def headers
        columns.map { |column| [column.to_s, { caption: I18n.t("vendor_management.po_overview_columns.#{column}") }] }
      end

      def empty_row_message
        I18n.t("vendor_management.purchase_orders_overview.no_pos")
      end
    end
  end
end
