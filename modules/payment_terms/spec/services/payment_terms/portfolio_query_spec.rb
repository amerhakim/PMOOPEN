# frozen_string_literal: true

#-- copyright
# OpenProject is an open source project management software.
# Copyright (C) the OpenProject GmbH
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License version 3.
#
# OpenProject is a fork of ChiliProject, which is a fork of Redmine. The copyright follows:
# Copyright (C) 2006-2013 Jean-Philippe Lang
# Copyright (C) 2010-2013 the ChiliProject Team
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License
# as published by the Free Software Foundation; either version 2
# of the License, or (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program; if not, write to the Free Software
# Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
#
# See COPYRIGHT and LICENSE files for more details.
#++

require "spec_helper"

RSpec.describe PaymentTerms::PortfolioQuery do
  let(:today) { Date.new(2026, 11, 8) }
  let(:admin) { create(:admin) }

  def project_with(name:, status: nil, active: true, dates: nil, lines: [])
    project = create(:project, name:, active:, status_code: status)
    PaymentTerms::ProjectDate.create!(project:, start_date: dates[0], end_date: dates[1]) if dates
    lines.each do |line|
      contract_line = PaymentTerms::ContractLine.create!(project:, name: "Line", component_value: line[:value], currency: line[:currency] || "QAR")
      line[:payments].to_a.each_with_index do |pay, i|
        PaymentTerms::Payment.create!(contract_line:, description: "Payment #{i}", value: pay[:value], entered_field: "value",
                                      invoiced: pay[:invoiced] || false, collected: pay[:collected] || false,
                                      expected_invoice_date: pay[:expected])
      end
    end
    project
  end

  def call(user: admin, **params) = described_class.new(user:, params:).call

  around { |example| travel_to(today) { example.run } }

  before do
    # the tests start from empty tables, the rates are part of the data
    ActiveRecord::Base.connection.execute("INSERT INTO currency_rates (code, rate_to_qar, created_at, updated_at) VALUES "                                           "('QAR', 1, NOW(), NOW()), ('SAR', 0.970667, NOW(), NOW()) ON CONFLICT (code) DO NOTHING")
    project_with(name: "Alpha", status: :finished, dates: [Date.new(2026, 1, 5), Date.new(2026, 10, 15)],
                 lines: [{ value: 1000, payments: [{ value: 600, invoiced: true, collected: true }, { value: 400, invoiced: true }] }])
    project_with(name: "Beta", status: :on_track, dates: [Date.new(2026, 9, 14), Date.new(2027, 3, 31)],
                 lines: [{ value: 100, currency: "SAR", payments: [{ value: 100, expected: Date.new(2026, 12, 10) }] }])
    project_with(name: "Gamma", status: :finished, active: false, dates: [Date.new(2025, 1, 1), Date.new(2025, 6, 30)],
                 lines: [{ value: 500, payments: [{ value: 500, invoiced: true, collected: true }] }])
    project_with(name: "Delta", lines: [{ value: 200, payments: [{ value: 200, expected: Date.new(2026, 9, 20) }] }])
  end

  it "counts every project and archived ones too, in QAR" do
    totals = call(period: "all")[:totals]

    expect(totals).to include(projects: 4, archived: 1)
    expect(totals[:contract]).to be_within(0.01).of(1000 + (100 * 0.970667) + 500 + 200)
    expect(totals[:invoiced]).to eq(1000 + 500)
    expect(totals[:collected]).to eq(600 + 500)
    expect(totals[:waiting]).to eq(400)
  end

  it "keeps the projects that were running in the period; those without dates only appear under all time" do
    expect(call(period: "3")[:totals]).to include(projects: 2, new_projects: 1, completed: 1, undated: 1)
    expect(call(period: "custom", from: "2025-01", to: "2025-12")[:totals]).to include(projects: 1, completed: 0, finished_in_period: 1, archived: 1)
    expect(call(period: "all")[:totals][:projects]).to eq(4)
  end

  it "adds up: active + completed + archived is the total, whatever the period" do
    %w[all 3 12].each do |period|
      totals = call(period:)[:totals]
      expect(totals[:active] + totals[:completed] + totals[:archived]).to eq(totals[:projects])
    end
    expect(call(period: "all")[:totals]).to include(active: 2, completed: 1, archived: 1)
  end

  it "active means neither completed nor archived" do
    expect(call(period: "all")[:totals][:active]).to eq(2)
  end

  it "filters by several statuses at once, and by none" do
    expect(call(period: "all", statuses: %w[finished on_track])[:totals][:projects]).to eq(3)
    expect(call(period: "all", statuses: [""])[:totals][:projects]).to eq(0)
  end

  it "splits the billing pipeline into what is late and what is coming" do
    pipeline = call(period: "3")[:pipeline]

    expect(pipeline[:overdue]).to eq(0) # the only late payment (Delta) has no dates, so the 3 month view leaves it out
    expect(pipeline[:months].pluck(:month)).to eq(%w[2026-11 2026-12 2027-01])
    expect(pipeline[:months].find { |m| m[:month] == "2026-12" }[:amount]).to be_within(0.01).of(100 * 0.970667)

    all = call(period: "all")[:pipeline]
    expect(all[:overdue]).to eq(200)
    expect(all[:overdue_payments]).to eq(1)
  end

  it "shows a PMO Director everything and a project manager only the projects he manages" do
    alpha = Project.find_by!(name: "Alpha")
    manager = create(:user, member_with_roles: { alpha => create(:project_role, name: "Project Manager") })
    director = create(:user, member_with_roles: { alpha => create(:project_role, name: "PMO Director") })
    outsider = create(:user, member_with_roles: { Project.find_by!(name: "Beta") => create(:project_role, name: "Member") })

    expect(call(user: manager, period: "all")[:totals][:projects]).to eq(1)
    expect(call(user: manager, period: "all")[:meta]).to include(role: "Project Manager", scope: "Your projects")
    expect(call(user: director, period: "all")[:totals][:projects]).to eq(4)
    expect(call(user: outsider, period: "all")[:totals][:projects]).to eq(0)
  end

  it "shows every project, and says so, to a member of the read-only Portfolio Viewers group, and nothing to a user outside it" do
    viewer = create(:user)
    create(:group, lastname: "Portfolio Viewers", members: [viewer])
    other_group = create(:user)
    create(:group, lastname: "Somebody Else", members: [other_group])

    shown = call(user: viewer, period: "all")

    expect(shown[:totals][:projects]).to eq(4)
    expect(shown[:meta]).to include(role: "Viewer", scope: "All projects")
    expect(call(user: other_group, period: "all")[:totals][:projects]).to eq(0)
  end

  it "lists who manages the projects shown, ranked by contract value, and counts the projects nobody manages" do
    role = create(:project_role, name: "Project Manager")
    alpha = Project.find_by!(name: "Alpha")
    beta = Project.find_by!(name: "Beta")
    create(:user, firstname: "Big", lastname: "Boss", member_with_roles: { alpha => role, beta => role })
    create(:user, firstname: "Solo", lastname: "Lead", member_with_roles: { Project.find_by!(name: "Delta") => create(:project_role, name: "Program Manager") })

    all = call(period: "all")

    expect(all[:managers].map { |m| [m[:name], m[:projects]] }).to eq([["Big Boss", 2], ["Solo Lead", 1]])
    expect(all[:dq][:no_manager]).to eq(1) # Gamma
    expect(call(period: "3")[:managers].pluck(:name)).to eq(["Big Boss"])
  end

  it "gives every big manager a colour of his own that stays with him, and tells a PMO Director which projects he manages himself" do
    manager_role = create(:project_role, name: "Project Manager")
    alpha = Project.find_by!(name: "Alpha")
    beta = Project.find_by!(name: "Beta")
    director = create(:user, firstname: "Dina", lastname: "Director",
                             member_with_roles: { alpha => create(:project_role, name: "PMO Director"), beta => manager_role })
    other = create(:user, firstname: "Omar", lastname: "Other", member_with_roles: { alpha => manager_role })

    all = call(user: director, period: "all")
    colours = all[:managers].pluck(:color)

    expect(all[:totals][:projects]).to eq(4) # the director sees everything
    expect(all[:me]).to include(projects: 1, me: true) # and manages Beta himself
    expect(all[:managers].find { |m| m[:me] }).to include(name: "Dina Director", projects: 1)
    expect(colours.compact.uniq.size).to eq(colours.compact.size)
    expect(call(user: director, period: "3")[:managers].find { |m| m[:id] == other.id }[:color])
      .to eq(all[:managers].find { |m| m[:id] == other.id }[:color])
  end

  it "shows a director who manages nothing himself as managing 0 projects" do
    director = create(:user, member_with_roles: { Project.find_by!(name: "Alpha") => create(:project_role, name: "PMO Director") })

    expect(call(user: director, period: "all")[:me]).to include(projects: 0)
  end

  describe "the project year and the By client figures" do
    let!(:od_field) { create(:string_project_custom_field, name: "O&D") }
    let!(:client_field) { create(:list_project_custom_field, name: "Client", possible_values: %w[Acme Zeta]) }

    def set_values(name, od: nil, client: nil)
      project = Project.find_by!(name:)
      values = {}
      values[od_field.id.to_s] = od if od
      values[client_field.id.to_s] = client_field.possible_values.find { |o| o.value == client }.id.to_s if client
      project.update!(custom_field_values: values)
    end

    before do
      set_values("Alpha", od: "25/101", client: "Acme") # the year of the O&D wins over the year it started (2026)
      set_values("Beta", od: "7", client: "Zeta")       # no year in the O&D: the year it started in (2026)
      set_values("Gamma", client: "Acme")               # no O&D: started in 2025
      # Delta has no O&D and no start date: no year
    end

    it "gives a project the year of its O&D number, else the year it started, else none" do
      expect(call[:options][:years]).to eq([2025, 2026, nil])
      expect(call(year: "2025")[:totals][:projects]).to eq(2)
      expect(call(year: "2026")[:totals][:projects]).to eq(1)
      expect(call(year: "none")[:totals][:projects]).to eq(1)
      expect(call(year: "2025")[:totals][:contract]).to eq(1000 + 500)
    end

    it "ignores a year that is not a year" do
      expect(call(year: "20x6")[:totals][:projects]).to eq(4)
    end

    it "sends the clients only when asked" do
      expect(call).not_to have_key(:clients)
      expect(call(with_clients: "1")).to have_key(:clients)
    end

    it "sums the contract, invoiced and collected of each client, and the open receivables by age" do
      PaymentTerms::Payment.joins(contract_line: :project).where(projects: { name: "Alpha" }).find_by!(value: 400)
                           .update_columns(expected_invoice_date: today - 400)
      rows = call(with_clients: "1")[:clients][:rows]
      acme = rows.find { |r| r[:name] == "Acme" }

      expect(rows.pluck(:name)).to eq(["Acme", "", "Zeta"]) # ranked by contract value; Delta has no client
      expect(acme).to include(projects: 2, contract: 1500, invoiced: 1500, collected: 1100, first_year: 2025, last_year: 2025)
      expect(acme).to include(verify: 400, collect: 0, fix: 0, wait: 0) # invoiced more than a year ago, not collected
      expect(rows.sum { |r| r[:contract] }).to be_within(0.01).of(call[:totals][:contract])
    end

    it "keeps every filter but the year when it counts the projects of each year, and follows the year in the rest" do
      clients = call(year: "2025", with_clients: "1")[:clients]

      expect(clients[:rows].pluck(:name)).to eq(["Acme"])
      expect(clients[:year_totals].pluck(:year)).to eq([2025, 2026, nil])
      expect(clients[:projects].pluck(:name)).to contain_exactly("Alpha", "Gamma")
    end
  end

  it "builds the Excel workbook from the same filtered rows" do
    xlsx = PaymentTerms::PortfolioExport.new(described_class.new(user: admin, params: { period: "all" })).call

    expect(xlsx.byteslice(0, 2)).to eq("PK")
  end
end
