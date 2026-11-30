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

RSpec.describe WorkPackages::DefaultQueryGeneratorService do
  let(:project) { build_stubbed(:project) }

  def props_of(result) = JSON.parse(result[:query_props])

  describe "the whole plan of a project" do
    subject(:result) { described_class.new(with_project: project).call(query_key: :full_plan) }

    it "is named after the view" do
      expect(result[:name]).to eq(:full_plan)
    end

    it "keeps every task: no filter, the plan's order and outline, one page for all of them, and no chart" do
      expect(props_of(result)).to include("f" => [], "t" => "id:asc", "hi" => true, "tv" => false, "pp" => Setting.apiv3_max_page_size)
    end

    it "shows dates, progress and predecessors" do
      expect(props_of(result)["c"]).to eq(%w[id type subject status startDate dueDate duration percentageDone predecessors])
    end

    it "is the first view of a project's menu and the one its page opens with" do
      generator = described_class.new(with_project: project)

      expect(generator.query_options.first).to eq(:full_plan)
      expect(generator.query_options).to include(:all_open, :latest_activity)
      expect(generator.default_query_key).to eq(:full_plan)
    end
  end

  describe "without a project" do
    it "has no plan view and keeps All open as the default" do
      generator = described_class.new(with_project: nil)

      expect(generator.call(query_key: :full_plan)).to be_nil
      expect(generator.query_options).not_to include(:full_plan)
      expect(generator.default_query_key).to eq(:all_open)
    end
  end
end
