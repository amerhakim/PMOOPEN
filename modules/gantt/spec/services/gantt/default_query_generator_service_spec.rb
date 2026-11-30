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

RSpec.describe Gantt::DefaultQueryGeneratorService do
  let(:project) { build_stubbed(:project) }

  def props_of(result) = JSON.parse(result[:query_props])

  describe "a project's chart" do
    subject(:result) { described_class.new(with_project: project).call }

    it "opens with the whole plan" do
      expect(result[:name]).to eq(:full_plan)
    end

    it "keeps every task: no filter, the plan's order and outline, one page for all of them" do
      props = props_of(result)

      expect(props).to include("f" => [], "t" => "id:asc", "hi" => true, "tv" => true, "pp" => Setting.apiv3_max_page_size)
    end

    it "shows progress and predecessors next to the dates" do
      expect(props_of(result)["c"]).to eq(%w[id type subject status startDate dueDate duration percentageDone predecessors])
    end

    it "offers the whole plan first, then All open and Milestones" do
      expect(described_class.new(with_project: project).query_options).to eq(%i[full_plan all_open milestones])
    end

    it "still builds the All open view" do
      all_open = described_class.new(with_project: project).call(query_key: :all_open)

      expect(props_of(all_open)["f"]).to eq([{ "n" => "status", "o" => "o", "v" => [] }])
    end
  end

  describe "the chart of all projects" do
    it "still opens with the open tasks" do
      result = described_class.new(with_project: nil).call

      expect(result[:name]).to eq(:all_open)
      expect(described_class.new(with_project: nil).query_options).to eq(%i[all_open milestones])
    end
  end
end
