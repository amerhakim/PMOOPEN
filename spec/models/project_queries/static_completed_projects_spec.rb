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

RSpec.describe ProjectQueries::Static, "completed projects" do
  shared_let(:admin) { create(:admin) }
  shared_let(:completed) { create(:project, name: "Done one", status_code: :finished) }
  shared_let(:on_track) { create(:project, name: "Going well", status_code: :on_track) }
  shared_let(:no_status) { create(:project, name: "No status yet", status_code: nil) }
  shared_let(:archived_completed) { create(:project, name: "Done and archived", status_code: :finished, active: false) }

  def names(id)
    User.execute_as(admin) { described_class.query(id).results.pluck(:name) }
  end

  it "lists the completed projects, and only them, on the Completed projects list" do
    expect(names(described_class::COMPLETED)).to contain_exactly("Done one")
  end

  it "takes the completed projects off the Active projects list, and keeps a project that has no status there" do
    active = names(described_class::ACTIVE)

    expect(active).to include("Going well", "No status yet")
    expect(active).not_to include("Done one", "Done and archived")
  end

  it "keeps archived projects on the Archived projects list, completed or not" do
    expect(names(described_class::ARCHIVED)).to include("Done and archived")
  end

  it "names the list" do
    expect(described_class.query(described_class::COMPLETED).name).to eq("Completed projects")
  end
end
