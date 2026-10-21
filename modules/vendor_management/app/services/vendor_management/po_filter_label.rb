module VendorManagement
  # A line of the purchase order dropdown on the Delivery notes / Vendor invoices pages: the number, then the
  # vendor and the value (and the project on the company-wide page), so a PO is recognised without opening it.
  class PoFilterLabel
    def self.call(purchase_order, with_project: false)
      value = ActionController::Base.helpers.number_to_currency(purchase_order.total_value, unit: "#{purchase_order.currency} ",
                                                                                            format: "%u%n")
      [purchase_order.po_number, purchase_order.vendor&.name, value,
       (purchase_order.project.name if with_project)].compact_blank.join(" · ")
    end
  end
end
