module VendorManagement
  # The figures above the Purchase Orders overview, all in Qatari riyals (see PurchaseOrder::QAR_RATES):
  #   - what the purchase orders in the list add up to, how much of it was paid to the vendors and what is left,
  #   - what the invoices of the projects those purchase orders belong to add up to (the project's value as
  #     the Invoices module has it: every invoice line that is not cancelled), and how much of it was invoiced,
  #   - how much of those invoices the client has paid (collected),
  #   - the difference between the invoices and the purchase orders (until the actual project costs are added).
  # The figures follow the list's filters. A project's invoices count once however many purchase orders it has,
  # and only for projects whose invoices the user may view (the Invoices module has its own permission).
  class PurchaseOrderSummary
    Result = Struct.new(:po_total, :paid_total, :remaining_total, :payment_count, :po_count, :project_count, :invoice_total, :invoiced_total, :invoice_project_count,
                        :hidden_project_count, :difference, :collected_total, :collected_count, keyword_init: true) do
      def invoices_visible? = !invoice_total.nil?
    end

    def initialize(scope, user)
      @scope = scope.except(:order, :includes, :preload, :eager_load)
      @user = user
    end

    def call
      po_total = @scope.sum(Arel.sql(PurchaseOrder.qar_value_sql("vendor_management_purchase_orders.total_value",
                                                                 "vendor_management_purchase_orders.currency")))
      paid_total = @scope.sum(Arel.sql(PurchaseOrder.qar_value_sql("vendor_management_purchase_orders.total_paid",
                                                                   "vendor_management_purchase_orders.currency")))
      payment_count = PoPayment.where(purchase_order_id: @scope.reselect("vendor_management_purchase_orders.id")).count
      project_ids = @scope.distinct.pluck("vendor_management_purchase_orders.project_id")
      visible_ids = ViewableProjects.for(@user, permission: :view_payment_terms, module_name: "payment_terms")
                                    .where(id: project_ids).pluck(:id)

      result = Result.new(po_total: po_total.to_f.round(2), paid_total: paid_total.to_f.round(2),
                          remaining_total: (po_total.to_f - paid_total.to_f).round(2), payment_count:, po_count: @scope.count, project_count: project_ids.size,
                          invoice_project_count: visible_ids.size, hidden_project_count: project_ids.size - visible_ids.size)
      return result if visible_ids.empty? && project_ids.any?

      lines = PaymentTerms::Payment.live.joins(:contract_line).where(payment_terms_contract_lines: { project_id: visible_ids })
      value = Arel.sql(PurchaseOrder.qar_value_sql("payment_terms_payments.value", "payment_terms_contract_lines.currency"))
      result.invoice_total = lines.sum(value).to_f.round(2)
      result.invoiced_total = lines.where(invoiced: true).sum(value).to_f.round(2)
      collected = lines.where(collected: true)
      result.collected_total = collected.sum(value).to_f.round(2)
      result.collected_count = collected.count
      result.difference = (result.invoice_total - result.po_total).round(2)
      result
    end
  end
end
