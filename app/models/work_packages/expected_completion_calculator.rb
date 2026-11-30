# frozen_string_literal: true

# How far through its schedule a task, a summary task or a whole project should be today, if everything ran exactly on
# plan. It is the "planned % complete" and is built the way MS Project builds its own % complete, so the two agree:
#
# * A task counts WORKING days only (the instance's working week and non-working days, the same calendar the MS Project
#   import brings in), not calendar days. A Friday or a public holiday inside the task does not move it forward.
# * A summary task or a project is NOT "today's position inside its overall span". It is the average of its real,
#   lowest-level tasks, each weighted by its own length in working days. Tasks that run one after the other therefore
#   contribute only once they have started, which is exactly how the actual % complete of the same summary is rolled
#   up.
#
# Today counts as elapsed (the status date is the end of the day), so a task that ends today is 100%.
class WorkPackages::ExpectedCompletionCalculator
  # [elapsed working days, total working days] of one task
  Progress = Struct.new(:elapsed, :total)

  def initialize(today: Date.current)
    @today = today
  end

  # Expected completion of a work package: a leaf by its own dates, a parent through its leaf tasks.
  def for_work_package(work_package)
    rows = leaf_rows(work_package)
    return percent_for_rows(rows) if rows.any?

    percent_for_span(work_package.derived_start_date || work_package.start_date,
                     work_package.derived_due_date || work_package.due_date)
  end

  # rows: [[start_date, due_date], ...] of the real tasks. Integer 0..100, or nil when nothing has dates.
  def percent_for_rows(rows)
    progress = rows.filter_map { |start, due| task_progress(start, due) }.select { |p| p.total.positive? }
    return nil if progress.empty?

    total = progress.sum(&:total)
    (progress.sum(&:elapsed).to_f / total * 100).round
  end

  # One range on its own (a single task, or a parent that has no task with dates underneath it).
  def percent_for_span(start, due)
    return nil if start.nil? || due.nil?
    return 0 if @today < start
    return 100 if @today >= due

    progress = task_progress(start, due)
    return 0 if progress.nil? || progress.total.zero?

    (progress.elapsed.to_f / progress.total * 100).round
  end

  def working_days_between(from, to)
    return 0 if to < from

    (from..to).count { |day| working_day?(day) }
  end

  private

  def task_progress(start, due)
    return nil if start.nil? || due.nil?

    Progress.new(working_days_between(start, [due, @today].min), working_days_between(start, due))
  end

  # The real tasks under a parent: descendants that have no children of their own and are not milestones (a milestone
  # has no length, MS Project gives it no weight either).
  def leaf_rows(work_package)
    rows = work_package.descendants
                       .joins(:type)
                       .where.not(start_date: nil)
                       .where.not(due_date: nil)
                       .pluck("work_packages.id", "work_packages.parent_id", "work_packages.start_date",
                              "work_packages.due_date", "types.is_milestone")
    return [] if rows.empty?

    parent_ids = work_package.descendants.where.not(parent_id: nil).pluck("work_packages.parent_id").to_set
    rows.reject { |id, _parent, _start, _due, milestone| milestone || parent_ids.include?(id) }
        .map { |_id, _parent, start, due, _milestone| [start, due] }
  end

  def working_day?(day)
    working_weekdays.include?(day.cwday) && !non_working_dates.include?(day)
  end

  def working_weekdays
    @working_weekdays ||= Array(Setting.working_days).map(&:to_i)
  end

  def non_working_dates
    @non_working_dates ||= RequestStore.fetch(:expected_completion_non_working_dates) { NonWorkingDay.pluck(:date).to_set }
  end
end
