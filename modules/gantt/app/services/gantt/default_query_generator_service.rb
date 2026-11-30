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

module ::Gantt
  class DefaultQueryGeneratorService
    DEFAULT_QUERY = :all_open
    # The whole plan of a project (see WorkPackages::DefaultQueryGeneratorService), what its Gantt chart opens with.
    FULL_PLAN_QUERY = ::WorkPackages::DefaultQueryGeneratorService::FULL_PLAN_QUERY
    QUERY_OPTIONS = [
      DEFAULT_QUERY,
      :milestones
    ].freeze
    PROJECT_QUERY_OPTIONS = [
      FULL_PLAN_QUERY,
      DEFAULT_QUERY,
      :milestones
    ].freeze

    PROJECT_DEFAULT_COLUMNS = %w[id type subject status startDate dueDate duration].freeze
    GLOBAL_DEFAULT_COLUMNS = %w[id project type subject status startDate dueDate duration].freeze

    DEFAULT_PARAMS =
      {
        tll: '{"left":"startDate","right":"dueDate","farRight":"subject"}',
        tzl: "auto",
        tv: true,
        hi: true,
        t: "start_date:asc"
      }.to_json.freeze

    attr_reader :project

    def initialize(with_project:)
      @project = with_project
    end

    # The views the Gantt chart menu offers; a project's first one is its whole plan.
    def query_options
      project.present? ? PROJECT_QUERY_OPTIONS : QUERY_OPTIONS
    end

    def default_query_key
      project.present? ? FULL_PLAN_QUERY : DEFAULT_QUERY
    end

    def call(query_key: default_query_key)
      params =
        case query_key
        when FULL_PLAN_QUERY
          self.class.full_plan_query(@project)
        when DEFAULT_QUERY
          self.class.all_open_query(@project)
        when :milestones
          self.class.milestones_query(@project)
        end

      return if params.nil?

      { query_props: params.to_json, name: query_key }
    end

    class << self
      def all_open_query(project)
        default_with_filter = add_columns(project)

        default_with_filter["f"] = [{ "n" => "status", "o" => "o", "v" => [] }]

        default_with_filter
      end

      # No filter at all (done and cancelled tasks stay), the plan's own order with its outline, and a page big enough
      # to hold the whole plan, so the chart is never cut off after the first rows.
      def full_plan_query(_project)
        timeline = JSON.parse(DEFAULT_PARAMS).slice("tll", "tzl", "tv")

        JSON.parse(::WorkPackages::DefaultQueryGeneratorService.full_plan_query.to_json).merge(timeline)
      end

      def milestones_query(project)
        default_with_filter = add_columns(project)

        milestones = milestone_ids(project)
        return if milestones.empty?

        default_with_filter["f"] = [{ "n" => "type", "o" => "=", "v" => milestones }]
        default_with_filter
      end

      def add_columns(project)
        default_with_filter = JSON
          .parse(Gantt::DefaultQueryGeneratorService::DEFAULT_PARAMS)

        default_with_filter["c"] = if project.present?
                                     Gantt::DefaultQueryGeneratorService::PROJECT_DEFAULT_COLUMNS
                                   else
                                     Gantt::DefaultQueryGeneratorService::GLOBAL_DEFAULT_COLUMNS
                                   end

        default_with_filter
      end

      def milestone_ids(project)
        if project.present?
          ::Type.milestone.enabled_in(project.id).pluck(:id).map(&:to_s)
        else
          ::Type.milestone.pluck(:id).map(&:to_s)
        end
      end

      def phase_ids(project)
        if project.present?
          ::Type
            .enabled_in(project.id)
            .where(name: I18n.t("seeds.standard.types.item_2.name", default: "Phase"))
            .pluck(:id)
            .map(&:to_s)
        else
          ::Type.where(name: "Phase").pluck(:id).map(&:to_s)
        end
      end
    end
  end
end
