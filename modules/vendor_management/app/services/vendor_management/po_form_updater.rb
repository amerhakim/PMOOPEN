module VendorManagement
  # The "Edit" page of a purchase order is the same page the AI review screen shows after a file is read:
  # header fields, the items table and the payment schedule, all editable at once. This builds that page's
  # data from an existing PO (form_for) and applies the saved form back onto the PO (call), changing the
  # existing lines and installments in place so delivery flags and payments are kept.
  class PoFormUpdater
    Result = Struct.new(:errors, keyword_init: true)

    class << self
      def form_for(po)
        {
          "pos" => [
            {
              "index" => 0, "po_number" => po.po_number, "issue_date" => po.issue_date&.iso8601, "currency" => po.currency,
              "vendor_id" => po.vendor_id, "supplier_name" => po.vendor&.name, "discount" => po.discount.to_f,
              "quotation_ref" => po.quotation_ref_no, "order_description" => po.order_description,
              "payment_terms" => po.payment_terms, "special_note" => po.special_note, "incoterm" => po.incoterm,
              "delivery_address" => po.delivery_address, "end_user_name" => po.end_user_name, "o_and_d" => po.o_and_d,
              "total_value" => po.total_value.to_f, "warnings" => [], "vendor_match" => nil,
              "lines" => po.po_line_items.order(:id).map { |l| line_hash(l) } + [blank_line],
              "installments" => po.po_installments.order(:position, :id).map { |r| installment_hash(r) } + [blank_installment]
            }
          ],
          "warnings" => []
        }
      end

      private

      def line_hash(line)
        { "id" => line.id, "section" => line.section_label, "part_no" => line.part_no, "description" => line.description,
          "quantity" => line.quantity.to_f, "unit_price" => line.unit_price.to_f, "line_total" => line.line_total.to_f, "flags" => [] }
      end

      def installment_hash(row)
        { "id" => row.id, "description" => row.description, "percent" => row.percent&.to_f, "amount" => row.amount.to_f,
          "due_on" => row.due_on&.iso8601 }
      end

      def blank_line
        { "id" => nil, "section" => nil, "part_no" => nil, "description" => nil, "quantity" => nil, "unit_price" => nil,
          "line_total" => 0, "flags" => [] }
      end

      def blank_installment
        { "id" => nil, "description" => nil, "percent" => nil, "amount" => nil, "due_on" => nil }
      end
    end

    def initialize(purchase_order, form)
      @po = purchase_order
      @form = (form || {}).values.first || {}
    end

    def call
      ActiveRecord::Base.transaction do
        update_header
        update_lines
        update_installments
        @po.recompute_total_value! if @po.po_line_items.exists?
      end
      Result.new(errors: [])
    rescue ActiveRecord::RecordInvalid => e
      Result.new(errors: [e.record.errors.full_messages.to_sentence])
    rescue ActiveRecord::RangeError
      Result.new(errors: ["A number is too large to be saved. Check the quantities, prices, percentages and amounts."])
    end

    private

    def text(key)
      @form[key].to_s.strip.presence
    end

    def update_header
      @po.update!(
        vendor: vendor, po_number: @form["po_number"].to_s.strip, issue_date: PoReader::Numbers.date(@form["issue_date"]),
        currency: @form["currency"].presence || @po.currency, quotation_ref_no: text("quotation_ref"),
        order_description: text("order_description"), payment_terms: text("payment_terms"), special_note: text("special_note"),
        incoterm: text("incoterm"), delivery_address: text("delivery_address"), end_user_name: text("end_user_name"),
        discount: [PoReader::Numbers.money(@form["discount"]).to_f.abs, 0].max
      )
    end

    def vendor
      if @form["vendor_id"].to_s == "new"
        name = @form["new_vendor_name"].to_s.strip
        raise_invalid("Vendor name is required.") if name.blank?
        Vendor.where("LOWER(name) = ?", name.downcase).first || Vendor.create!(name:, status: "active")
      else
        Vendor.find_by(id: @form["vendor_id"]) || @po.vendor || raise_invalid("Choose a vendor.")
      end
    end

    def update_lines
      (@form["lines"] || {}).values.each do |row|
        skip = row["skip"].to_s == "1"
        if row["id"].present?
          line = @po.po_line_items.find_by(id: row["id"])
          next unless line

          skip ? line.destroy! : line.update!(line_attributes(row, line))
        elsif !skip && row["description"].to_s.strip.present?
          @po.po_line_items.create!(line_attributes(row, nil).merge(item_type: item_type(row)))
        end
      end
    end

    def line_attributes(row, line)
      quantity = PoReader::Numbers.parse(row["quantity"])
      {
        section_label: row["section"].to_s.strip.presence, part_no: row["part_no"].to_s.strip.presence,
        description: row["description"].to_s.strip, quantity: quantity || line&.quantity || 1,
        unit_price: row["unit_price"].to_s.strip.empty? ? (line&.unit_price || 0) : [PoReader::Numbers.money(row["unit_price"]).to_f, 0].max
      }
    end

    def item_type(row)
      text = "#{row['description']} #{row['section']}"
      PoReader::Creator::KEYWORDS.find { |_type, regex| text.match?(regex) }&.first || "hardware"
    end

    def update_installments
      (@form["installments"] || {}).values.each do |row|
        skip = row["skip"].to_s == "1"
        if row["id"].present?
          item = @po.po_installments.find_by(id: row["id"])
          next unless item

          skip ? item.destroy! : item.update!(installment_attributes(row))
        elsif !skip && row["amount"].to_s.strip.present?
          @po.po_installments.create!(installment_attributes(row).merge(position: (@po.po_installments.maximum(:position) || -1) + 1))
        end
      end
    end

    def installment_attributes(row)
      percent = Float(row["percent"].to_s.delete("%").strip.tr(",", "."), exception: false)
      {
        description: row["description"].to_s.strip.presence || "Payment",
        percent: percent && percent.positive? && percent <= 100 ? percent.round(3) : nil,
        amount: PoReader::Numbers.money(row["amount"]) || 0, due_on: PoReader::Numbers.date(row["due_on"])
      }
    end

    def raise_invalid(message)
      record = PurchaseOrder.new
      record.errors.add(:base, message)
      raise ActiveRecord::RecordInvalid, record
    end
  end
end
