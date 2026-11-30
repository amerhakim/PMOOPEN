# The "PMO - All Projects - High-Level Status" report: All, Active, Archived and Completed pages in the sidebar (the same
# table, split by the state of the project). Everything is read from the projects; the remarks are the Status Description.
class HighLevelStatusController < ApplicationController
  layout "global"
  helper PaymentTermsHelper

  before_action :require_login
  no_authorization_required! :index, :active, :archived, :completed, :export

  menu_item :high_level_status_all, only: :index
  menu_item :high_level_status_active, only: :active
  menu_item :high_level_status_archived, only: :archived
  menu_item :high_level_status_completed, only: :completed

  helper_method :list_path

  def index = show("all")
  def active = show("active")
  def archived = show("archived")
  def completed = show("completed")

  def export
    state = PaymentTerms::HighLevelStatusQuery::STATES.include?(params[:state]) ? params[:state] : "all"
    result = query(state).call(limit: nil)
    send_data PaymentTerms::HighLevelStatusExport.new(result.rows).call,
              filename: "pmo-high-level-status-#{state}-#{Date.current.iso8601}.xlsx",
              type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  end

  private

  def show(state)
    @state = state
    @query = query(state)
    @result = @query.call
    render :index
  end

  def query(state)
    column_filters = params.fetch(:q, {}).permit(*(PaymentTerms::HighLevelStatusQuery::FILTERS - [:status]), status: []).to_h
    PaymentTerms::HighLevelStatusQuery.new(user: User.current, state:, params: column_filters.merge(params.permit(:sort, :dir).to_h))
  end

  # The page's own address with what is typed in the column filters and the sort kept (or changed through `extra`).
  def list_path(extra = {})
    base = { "all" => :high_level_status_path, "active" => :high_level_status_active_path,
             "archived" => :high_level_status_archived_path, "completed" => :high_level_status_completed_path }.fetch(@state)
    send(base, { q: @query.filters.compact_blank.presence, sort: @query.sort, dir: @query.dir }.merge(extra).compact_blank)
  end
end
