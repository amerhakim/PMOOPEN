module RaidLog
  # Studies a project's work packages (dates, progress, owners, dependencies) and turns what it finds into draft
  # RAID entries -- Risks, Issues, Actions and a Decision. The reading is plain code over the real data, so it is
  # instant and every draft says exactly which work packages it is about; nothing here is invented.
  # Returns drafts only (never saves); the person reviews them in the same screen as the AI-written ones.
  class WorkPackageAnalyzer
    SOON_DAYS = 14
    STALE_DAYS = 30
    WORKLOAD_LIMIT = 8
    MAX_DRAFTS = 10
    LIST_LIMIT = 6

    Draft = Struct.new(:type_name, :severity, :subject, :description, :fields, keyword_init: true)

    def initialize(project, today: Date.current)
      @project = project
      @today = today
    end

    def call
      return [] if work_packages.empty?

      drafts = []
      drafts.concat(overdue_milestones)
      drafts << overdue_tasks
      drafts << late_predecessors
      drafts << late_starts
      drafts << due_soon
      drafts.concat(workload)
      drafts << unassigned
      drafts << undated
      drafts << stale
      drafts << rebaseline_decision
      drafts.compact.sort_by { |d| -d.severity }.first(MAX_DRAFTS)
    end

    private

    def raid_type_ids
      @raid_type_ids ||= Type.where(name: LogTypeFields.type_names).pluck(:id)
    end

    def work_packages
      @work_packages ||= @project.work_packages.where.not(type_id: raid_type_ids).includes(:status, :assigned_to, :type).to_a
    end

    def open_wps
      @open_wps ||= work_packages.reject { |wp| wp.status&.is_closed? }
    end

    def summary?(wp)
      wp.type&.name == "Summary task" || wp.type&.is_milestone?
    end

    def leaves
      @leaves ||= open_wps.reject { |wp| wp.type&.name == "Summary task" }
    end

    def done(wp)
      wp.done_ratio.to_i
    end

    def late_days(wp)
      (@today - wp.due_date).to_i
    end

    def owner_of(wp)
      wp.assigned_to&.name || "nobody assigned"
    end

    def line(wp, extra = nil)
      ["• #{wp.subject.to_s.truncate(60)}", extra, "#{done(wp)}% done", owner_of(wp)].compact.join(" - ")
    end

    def list(wps, &extra)
      shown = wps.first(LIST_LIMIT).map { |wp| line(wp, extra&.call(wp)) }
      shown << "• ... and #{wps.size - LIST_LIMIT} more" if wps.size > LIST_LIMIT
      shown.join("\n")
    end

    def note
      "Drafted from the project's work packages on #{@today.iso8601}."
    end

    def overdue_list
      @overdue_list ||= leaves.select { |wp| wp.due_date && wp.due_date < @today && done(wp) < 100 }.sort_by(&:due_date)
    end

    def overdue_milestones
      open_wps.select { |wp| summary?(wp) && wp.due_date && wp.due_date < @today && done(wp) < 100 }
              .sort_by(&:due_date).first(3).map do |wp|
        Draft.new(
          type_name: "Issue", severity: 90 + [late_days(wp), 30].min,
          subject: "#{wp.type.name} \"#{wp.subject.to_s.truncate(70)}\" is #{late_days(wp)} days past its finish date",
          description: "It was due on #{wp.due_date.iso8601} and is #{done(wp)}% done (#{owner_of(wp)}). Work that depends on it is exposed.",
          fields: { "Issue Type" => "Schedule", "Issue Impact" => "High", "RAID Status" => "Open", "Notes" => note }
        )
      end
    end

    def overdue_tasks
      return nil if overdue_list.empty?

      count = overdue_list.size
      Draft.new(
        type_name: "Issue", severity: 70 + [count, 20].min,
        subject: "#{count} task#{'s' if count != 1} past the due date",
        description: "Open tasks that should already be finished:\n#{list(overdue_list) do |wp|
          "due #{wp.due_date.iso8601} (#{late_days(wp)} days late)"
        end}",
        fields: { "Issue Type" => "Schedule", "Issue Impact" => (count >= 5 ? "High" : "Medium"), "RAID Status" => "Open",
                  "Root Cause" => "", "Notes" => note }
      )
    end

    def late_predecessors
      late_ids = overdue_list.map(&:id)
      return nil if late_ids.empty?

      relations = Relation.where(relation_type: "follows", to_id: late_ids).to_a
      successors = relations.filter_map { |r| work_packages.find { |wp| wp.id == r.from_id && !wp.status&.is_closed? } }.uniq
      return nil if successors.empty?

      Draft.new(
        type_name: "Risk", severity: 80 + [successors.size, 15].min,
        subject: "Late predecessor tasks put #{successors.size} dependent task#{'s' if successors.size != 1} at risk",
        description: "These tasks cannot start on time because what they follow is overdue:\n#{list(successors) do |wp|
          wp.start_date ? "planned start #{wp.start_date.iso8601}" : nil
        end}",
        fields: { "Risk Type" => "Schedule", "Probability" => "High", "Impact" => (successors.size >= 4 ? "High" : "Medium"),
                  "Risk Status" => "Open", "Mitigation Action" => "Recover the late predecessor tasks first or re-sequence the dependent work.", "Notes" => note }
      )
    end

    def late_starts
      wps = leaves.select do |wp|
        wp.start_date && wp.start_date < @today && done(wp).zero? && (wp.due_date.nil? || wp.due_date >= @today)
      end
      return nil if wps.empty?

      Draft.new(
        type_name: "Risk", severity: 55 + [wps.size, 15].min,
        subject: "#{wps.size} task#{'s' if wps.size != 1} should have started but show no progress",
        description: "Planned start has passed and progress is 0%:\n#{list(wps) do |wp|
          "planned start #{wp.start_date.iso8601}"
        end}",
        fields: { "Risk Type" => "Schedule", "Probability" => (wps.size >= 5 ? "High" : "Medium"), "Impact" => "Medium",
                  "Risk Status" => "Open", "Mitigation Action" => "Confirm with the owners whether work started, update progress, and re-plan anything that is blocked.", "Notes" => note }
      )
    end

    def due_soon
      wps = leaves.select do |wp|
        wp.due_date && wp.due_date >= @today && wp.due_date <= @today + SOON_DAYS && done(wp) < 50
      end.sort_by(&:due_date)
      return nil if wps.empty?

      Draft.new(
        type_name: "Risk", severity: 60 + [wps.size, 15].min,
        subject: "#{wps.size} task#{'s' if wps.size != 1} due within #{SOON_DAYS} days are less than half done",
        description: "Likely to slip unless effort increases:\n#{list(wps) { |wp| "due #{wp.due_date.iso8601}" }}",
        fields: { "Risk Type" => "Schedule", "Probability" => "High", "Impact" => (wps.size >= 4 ? "High" : "Medium"),
                  "Risk Status" => "Open", "Mitigation Action" => "Review capacity with the owners and add resources or move the dates now.", "Notes" => note }
      )
    end

    def workload
      upcoming = leaves.select { |wp| wp.assigned_to && wp.due_date && wp.due_date <= @today + 30 && done(wp) < 100 }
      upcoming.group_by(&:assigned_to).select { |_user, wps| wps.size >= WORKLOAD_LIMIT }.first(2).map do |user, wps|
        Draft.new(
          type_name: "Risk", severity: 50 + [wps.size, 10].min,
          subject: "#{user.name} has #{wps.size} open tasks due within 30 days",
          description: "Concentrated workload on one person:\n#{list(wps.sort_by(&:due_date)) do |wp|
            "due #{wp.due_date.iso8601}"
          end}",
          fields: { "Risk Type" => "Resource", "Probability" => "Medium", "Impact" => "Medium", "Risk Status" => "Open",
                    "Owner" => user.name, "Mitigation Action" => "Rebalance tasks or add support for #{user.name}.", "Notes" => note }
        )
      end
    end

    def unassigned
      wps = leaves.select { |wp| wp.assigned_to.nil? && done(wp) < 100 && (wp.start_date.nil? || wp.start_date <= @today + 60) }
      return nil if wps.empty?

      Draft.new(
        type_name: "Action", severity: 40 + [wps.size, 10].min,
        subject: "Assign an owner to #{wps.size} unassigned task#{'s' if wps.size != 1}",
        description: "Open tasks with nobody responsible:\n#{list(wps)}",
        fields: { "Action Category" => "Resources", "RAID Status" => "Open", "Notes" => note }
      )
    end

    def undated
      wps = leaves.select { |wp| wp.start_date.nil? && wp.due_date.nil? }
      return nil if wps.empty?

      Draft.new(
        type_name: "Action", severity: 30 + [wps.size, 10].min,
        subject: "Add dates to #{wps.size} undated task#{'s' if wps.size != 1}",
        description: "These tasks have no start or finish date, so they cannot be tracked:\n#{list(wps)}",
        fields: { "Action Category" => "Planning", "RAID Status" => "Open", "Notes" => note }
      )
    end

    def stale
      cutoff = @today - STALE_DAYS
      wps = leaves.select do |wp|
        wp.start_date && wp.start_date < cutoff && done(wp) < 100 && wp.updated_at.to_date < cutoff && !overdue_list.include?(wp)
      end
      return nil if wps.empty?

      Draft.new(
        type_name: "Action", severity: 35 + [wps.size, 10].min,
        subject: "Review #{wps.size} task#{'s' if wps.size != 1} with no update for #{STALE_DAYS}+ days",
        description: "Started long ago and not touched since:\n#{list(wps) do |wp|
          "last update #{wp.updated_at.to_date.iso8601}"
        end}",
        fields: { "Action Category" => "Governance / Comms / Planning", "RAID Status" => "Open", "Notes" => note }
      )
    end

    def rebaseline_decision
      return nil unless overdue_list.size >= 10 || (leaves.any? && overdue_list.size * 100 / leaves.size >= 30)

      Draft.new(
        type_name: "Decision", severity: 65,
        subject: "Decide whether to re-baseline the schedule",
        description: "#{overdue_list.size} of #{leaves.size} open tasks are past their due date. Agree whether to recover the plan or set new dates.",
        fields: { "Decision Category" => "Schedule", "Decision Status" => "Pending", "Notes" => note }
      )
    end
  end
end
