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

RSpec.describe PaymentTerms::ProjectDate do
  let(:project) { create(:project) }
  let(:milestone_type) { create(:type, is_milestone: true) }
  let(:milestone) { create(:work_package, project:, type: milestone_type, start_date: Date.new(2027, 2, 26), due_date: Date.new(2027, 2, 26)) }

  before { project.types << milestone_type }

  it "uses the hand-picked dates" do
    dates = described_class.create!(project:, start_date: Date.new(2026, 9, 14), end_date: Date.new(2027, 3, 31))

    expect([dates.start_on, dates.end_on]).to eq([Date.new(2026, 9, 14), Date.new(2027, 3, 31)])
  end

  it "takes an end from a milestone, drops the hand-picked date, and follows the milestone when it moves" do
    dates = described_class.create!(project:, start_date: Date.new(2026, 9, 14), end_date: Date.new(2030, 1, 1), end_milestone: milestone)

    expect(dates.end_date).to be_nil
    expect(dates.end_on).to eq(Date.new(2027, 2, 26))

    milestone.update_columns(start_date: Date.new(2027, 4, 15), due_date: Date.new(2027, 4, 15))
    expect(described_class.find(dates.id).end_on).to eq(Date.new(2027, 4, 15))
  end

  it "refuses a milestone of another project" do
    other = create(:work_package, project: create(:project, types: [milestone_type]), type: milestone_type, due_date: Date.new(2027, 1, 1))

    expect(described_class.new(project:, end_milestone: other)).not_to be_valid
  end

  it "refuses an end before the start, whether the dates are typed or come from milestones" do
    expect(described_class.new(project:, start_date: Date.new(2028, 1, 1), end_date: Date.new(2027, 3, 31))).not_to be_valid
    expect(described_class.new(project:, start_date: Date.new(2028, 1, 1), end_milestone: milestone)).not_to be_valid
  end

  it "offers only the milestones that have a date" do
    milestone
    create(:work_package, project:, type: milestone_type, start_date: nil, due_date: nil)
    create(:work_package, project:, subject: "Not a milestone")

    expect(described_class.milestones_of(project)).to contain_exactly(milestone)
  end
end
