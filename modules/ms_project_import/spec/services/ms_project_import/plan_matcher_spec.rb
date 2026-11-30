require "spec_helper"

RSpec.describe MsProjectImport::PlanMatcher do
  let(:user) { create(:admin) }
  let(:project) { create(:project, types: [create(:type, name: "Task"), create(:type, name: "Summary task")]) }

  before do
    create(:default_status)
    create(:default_priority)
    allow(Setting).to receive(:work_package_done_ratio).and_return("field")
    MsProjectImport::CreateWorkPackagesService.new(project:, user:, parsed: { tasks: plan }, source_filename: "plan.mpp").call
  end

  let(:plan) { (1..6).map { |i| task(i, "Task #{i}") } }

  def task(uid, name)
    { unique_id: uid, name:, parent_task_unique_id: nil, start: "2026-01-05T08:00:00.0", finish: "2026-01-09T17:00:00.0",
      percent_complete: 0.0, summary: false, milestone: false, predecessors: [] }
  end

  def match(tasks, filename) = described_class.new(project:, tasks:, filename:).call

  it "keeps the file name when the project already knows it" do
    expect(match([task(1, "Other")], "plan.mpp")).to eq("plan.mpp")
  end

  it "takes another file name for the plan when most tasks are the plan's tasks" do
    expect(match(plan + [task(7, "Added later")], "copy of plan.mpp")).to eq("plan.mpp")
  end

  it "ignores case and spacing in names" do
    renamed = plan.map { |t| t.merge(name: "  #{t[:name].upcase}  ") }

    expect(match(renamed, "plan v2.mpp")).to eq("plan.mpp")
  end

  it "still matches when a few tasks were removed or renamed" do
    changed = plan.first(4) + [task(5, "Renamed here"), task(6, "Renamed too")]

    expect(match(changed, "plan v2.mpp")).to eq("plan.mpp")
  end

  it "does not match a different plan that happens to reuse the task ids" do
    other = (1..6).map { |i| task(i, "Kitchen step #{i}") }

    expect(match(other, "kitchen.mpp")).to eq("kitchen.mpp")
  end

  it "does not match when only the names, not the task ids, are the same" do
    shifted = (1..6).map { |i| task(i + 10, "Task #{i}") }

    expect(match(shifted, "plan v2.mpp")).to eq("plan v2.mpp")
  end

  it "is a new plan in a project that has none" do
    empty = create(:project)

    expect(described_class.new(project: empty, tasks: plan, filename: "plan v2.mpp").call).to eq("plan v2.mpp")
  end
end
