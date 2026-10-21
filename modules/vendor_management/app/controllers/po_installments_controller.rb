class PoInstallmentsController < ApplicationController
  before_action :find_project
  before_action :authorize
  before_action :find_installment, only: %i[edit update destroy]

  def edit; end

  def create
    po = VendorManagement::PurchaseOrder.without_blobs.where(project: @project).find(params[:purchase_order_id])
    installment = po.po_installments.new(installment_attributes(po).merge(position: (po.po_installments.maximum(:position) || -1) + 1))
    if installment.save
      redirect_to back_path(po), notice: t("vendor_management.po_schedule.added")
    else
      redirect_to back_path(po), alert: installment.errors.full_messages.to_sentence
    end
  end

  def update
    po = @installment.purchase_order
    if @installment.update(installment_attributes(po, @installment))
      redirect_to back_path(po), notice: t("vendor_management.po_schedule.updated")
    else
      render :edit
    end
  end

  def destroy
    po = @installment.purchase_order
    @installment.destroy
    redirect_to back_path(po), notice: t("vendor_management.po_schedule.deleted")
  end

  private

  def find_project
    @project = Project.find(params[:project_id])
  end

  def find_installment
    @installment = VendorManagement::PoInstallment.joins(:purchase_order).where(vendor_management_purchase_orders: { project_id: @project.id }).find(params[:id])
  end

  # The percentage and the amount follow each other against the PO's value: whichever one is typed gives the other.
  def installment_attributes(po, existing = nil)
    p = params.require(:po_installment).permit(:description, :percent, :amount, :due_on)
    total = po.total_value.to_f
    percent = Numbers.parse(p[:percent])
    amount = Numbers.money(p[:amount])
    percent_changed = existing.nil? || percent != existing.percent&.to_f
    amount_changed = existing.nil? || amount != existing.amount&.to_f
    if total.positive?
      if amount.nil? && percent
        amount = (total * percent / 100).round(2)
      elsif percent.nil? && amount
        percent = (amount / total * 100).round(3)
      elsif percent && amount && percent_changed && !amount_changed
        amount = (total * percent / 100).round(2)
      elsif percent && amount && amount_changed && !percent_changed
        percent = (amount / total * 100).round(3)
      end
    end
    { description: p[:description].to_s.strip, percent:, amount:, due_on: p[:due_on].presence }
  end

  def back_path(po)
    projects_edit_vendor_management_purchase_order_path(@project, po, anchor: "po-schedule")
  end

  Numbers = VendorManagement::PoReader::Numbers
end
