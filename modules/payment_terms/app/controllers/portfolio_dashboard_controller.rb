class PortfolioDashboardController < ApplicationController
  # Explicit layout for every action (an only:/except: condition would leave the others with no layout at all, see
  # PmoDashboardController).
  layout "global"

  before_action :require_login

  # No single project to authorize against: the query itself limits the rows to what the user may see (every project
  # for a PMO Director or an admin, the managed projects for the others).
  no_authorization_required! :show, :data, :export

  menu_item :portfolio_dashboard

  def show; end

  def data
    render json: query.call
  end

  def export
    send_data PaymentTerms::PortfolioExport.new(query).call,
              filename: "portfolio-dashboard-#{Date.current.iso8601}.xlsx",
              type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  end

  private

  def query
    PaymentTerms::PortfolioQuery.new(user: User.current, params: filter_params)
  end

  def filter_params
    params.permit(:period, :from, :to, :department, :client, :country, :year, :with_clients, statuses: []).to_h
  end
end
