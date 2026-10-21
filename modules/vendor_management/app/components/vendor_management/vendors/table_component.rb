module VendorManagement
  module Vendors
    # Mirrors core's own Statuses::TableComponent / Users::TableComponent --
    # a real sortable <table> (not the card-list BorderBoxListComponent
    # used before) built on the shared ::TableComponent/::RowComponent
    # base classes core uses for its own admin lists.
    class TableComponent < ::TableComponent
      columns :name, :category, :country, :contact_name, :contact_email, :contact_phone, :status, :po_count, :total_qar
      sortable_columns :name, :category, :country, :contact_name, :contact_email, :contact_phone, :status, :po_count, :total_qar

      options :can_edit
      options :can_delete

      def initial_sort
        %i[name asc]
      end

      # the list joins in each vendor's purchase order figures, so the sort names are spelled out
      def initial_sort_correlation
        ["vendor_management_vendors.name", "asc"]
      end

      def sortable_columns_correlation
        {
          "name" => "vendor_management_vendors.name", "category" => "category_text", "country" => "vendor_management_vendors.country",
          "contact_name" => "vendor_management_vendors.contact_name", "contact_email" => "vendor_management_vendors.contact_email",
          "contact_phone" => "vendor_management_vendors.contact_phone", "status" => "vendor_management_vendors.status",
          "po_count" => "po_count", "total_qar" => "total_qar"
        }.with_indifferent_access
      end

      def container_class
        "vm-white-head"
      end

      def headers
        columns.map { |column| [column.to_s, { caption: I18n.t("vendor_management.columns.#{column}") }] }
      end

      def empty_row_message
        I18n.t("vendor_management.index.no_vendors")
      end
    end
  end
end
