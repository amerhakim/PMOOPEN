require "spec_helper"

# % Complete like MS Project: summary tasks are the duration-weighted average of the tasks without children below them
RSpec.describe "MS Project style % complete" do
  let(:project) { create(:project) }
  let(:user) { create(:admin) }
  let(:status) { create(:status) }
  let(:type) { create(:type_task) }
  let(:priority) { create(:priority) }

  def task(subject, parent: nil, duration: nil, done: nil)
    create(:work_package, project:, type:, status:, priority:, author: user, subject:, parent:, duration:, done_ratio: done,
                          start_date: Date.new(2026, 11, 2), due_date: duration ? Date.new(2026, 11, 2) + (duration - 1) : nil)
  end

  before { allow(Setting).to receive(:work_package_done_ratio).and_return("field") }

  it "counts every task by its duration, with tasks that have no progress at 0 %" do
    summary = task("Project")
    done = task("Done task", parent: summary, duration: 2, done: 100)
    open_task = task("Open task", parent: summary, duration: 8)
    task("Another open", parent: summary, duration: 10, done: nil)

    MsProjectImport::ProgressRebuild.call
    summary.reload

    expect(summary.derived_estimated_hours).to eq(20 * 8)
    expect(summary.derived_done_ratio).to eq(10) # 2 of 20 days
    expect(open_task.reload.remaining_hours).to eq(8 * 8)
    expect(done.reload.remaining_hours).to eq(0)
  end

  it "does not count the own work of a summary task again, on any level" do
    top = task("Top", duration: 20) # an imported summary task has a duration of its own
    group = task("Group", parent: top, duration: 10)
    task("A", parent: group, duration: 4, done: 100)
    task("B", parent: group, duration: 6)
    task("C", parent: top, duration: 10)

    MsProjectImport::ProgressRebuild.call

    expect(top.reload.derived_estimated_hours).to eq(20 * 8)
    expect(top.derived_done_ratio).to eq(20) # 4 of 20 leaf days
    expect(group.reload.derived_done_ratio).to eq(40)
  end

  it "is what the normal update of the ancestors gives when a task is edited" do
    summary = task("Project")
    first = task("First", parent: summary, duration: 5)
    task("Second", parent: summary, duration: 5)

    WorkPackages::UpdateService.new(user:, model: first).call(done_ratio: 100).tap { |r| expect(r).to be_success }

    expect(summary.reload.derived_done_ratio).to eq(50)
    expect(summary.derived_estimated_hours).to eq(10 * 8)
  end

  it "can be limited to some projects and does nothing in a dry run" do
    summary = task("Project")
    task("A", parent: summary, duration: 4, done: 100)
    task("B", parent: summary, duration: 4)
    summary.update_columns(derived_done_ratio: 99)

    MsProjectImport::ProgressRebuild.call(project_ids: [project.id], dry_run: true)
    expect(summary.reload.derived_done_ratio).to eq(99)

    MsProjectImport::ProgressRebuild.call(project_ids: [project.id])
    expect(summary.reload.derived_done_ratio).to eq(50)
  end
end
