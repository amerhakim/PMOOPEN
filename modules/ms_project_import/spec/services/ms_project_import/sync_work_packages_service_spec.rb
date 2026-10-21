require "spec_helper"

RSpec.describe MsProjectImport::SyncWorkPackagesService do
  let(:user) { create(:admin) }
  let(:project) { create(:project, types: [task_type, milestone_type, summary_type]) }
  let(:task_type) { create(:type, name: "Task") }
  let(:milestone_type) { create(:type, name: "Milestone") }
  let(:summary_type) { create(:type, name: "Summary task") }
  let(:filename) { "plan.mpp" }
  let(:version1) do
    { tasks: [
      task(1, "Phase", summary: true),
      task(2, "Design", parent: 1),
      task(3, "Build", parent: 1, predecessors: [2]),
      task(4, "Test", parent: 1)
    ] }
  end
  let(:version2) do
    { tasks: [
      task(1, "Phase", summary: true),
      task(2, "Design", parent: 1, percent: 60.0),
      task(3, "Build", parent: 1),
      task(5, "Deploy", parent: 1, predecessors: [3])
    ] }
  end

  before do
    create(:default_status)
    create(:default_priority)
    allow(Setting).to receive(:work_package_done_ratio).and_return("field")
  end

  def task(uid, name, parent: nil, start: "2026-01-05T08:00:00.0", finish: "2026-01-09T17:00:00.0", percent: 0.0, summary: false,
           predecessors: [])
    { unique_id: uid, name:, parent_task_unique_id: parent, start:, finish:, percent_complete: percent, summary:, milestone: false,
      predecessors: predecessors.map { |pred| { predecessor_task_unique_id: pred, successor_task_unique_id: uid, lag: 0 } } }
  end

  def import!(parsed, source_filename: filename)
    MsProjectImport::CreateWorkPackagesService.new(project:, user:, parsed:, source_filename:).call
  end

  def sync(new_parsed, old_parsed)
    described_class.new(project:, user:, parsed: new_parsed, previous_parsed: old_parsed, source_filename: filename).call
  end

  def wp(name) = WorkPackage.find_by(project:, subject: name)

  it "applies only what changed between the two versions: % complete, a removed task, an added task, dependencies" do
    import!(version1)
    expect(MsProjectImport::TaskLink.where(project:, source_filename: filename).count).to eq(4)
    wp("Build").update_columns(subject: "Build (renamed here)") # an edit made in OpenProject to something the file did not change

    result = sync(version2, version1)

    expect([result.added, result.updated, result.removed]).to eq([1, 1, 1])
    expect(wp("Design").done_ratio).to eq(60)
    expect(wp("Test")).to be_nil
    expect(wp("Deploy").parent).to eq(wp("Phase"))
    expect(wp("Build (renamed here)")).to be_present
    follows = Relation.where(relation_type: Relation::TYPE_FOLLOWS).pluck(:from_id, :to_id)
    expect(follows).to contain_exactly([wp("Deploy").id, wp("Build (renamed here)").id])
    expect(result.relations_added).to eq(1)
    expect(result.relations_removed).to eq(1)
  end

  it "does nothing when the file did not change" do
    import!(version1)
    count = WorkPackage.where(project:).count

    result = sync(version1, version1)

    expect([result.added, result.updated, result.removed, result.relations_added,
            result.relations_removed]).to eq([0, 0, 0, 0, 0])
    expect(WorkPackage.where(project:).count).to eq(count)
  end

  it "keeps what somebody deleted on purpose and what was added by hand" do
    import!(version1)
    wp("Test").destroy
    manual = create(:work_package, project:, type: task_type, subject: "Added by hand", parent: wp("Phase"))

    sync(version1.merge(tasks: version1[:tasks] + [task(6, "New one", parent: 1)]), version1)

    expect(wp("Test")).to be_nil # still gone: it was in the old file as well
    expect(manual.reload).to be_present
    expect(wp("New one")).to be_present
  end

  it "keeps a removed task that a payment is linked to, and says so" do
    import!(version1)
    line = PaymentTerms::ContractLine.create!(project:, name: "Line", component_value: 100, currency: "QAR")
    PaymentTerms::Payment.create!(contract_line: line, description: "On test", percent: 100, milestone: wp("Test"))

    result = sync(version2, version1)

    expect(wp("Test")).to be_present
    expect(result.kept).to eq(["Test"])
    expect(result.removed).to eq(0)
  end

  it "matches the work packages by name and parent when the project was imported before links were kept" do
    import!(version1, source_filename: nil)
    expect(MsProjectImport::TaskLink.where(project:).count).to eq(0)

    result = sync(version2, version1)

    expect([result.added, result.updated, result.removed]).to eq([1, 1, 1])
    expect(wp("Design").done_ratio).to eq(60)
    expect(MsProjectImport::TaskLink.where(project:, source_filename: filename).count).to eq(4)
  end

  it "moves a task to another parent and renames it" do
    import!(version1)
    changed = { tasks: [task(1, "Phase", summary: true), task(2, "Design v2", parent: 1),
                        task(3, "Build", parent: 1, predecessors: [2]), task(4, "Test", parent: 2)] }

    sync(changed, version1)

    expect(wp("Design v2")).to be_present
    expect(wp("Test").parent).to eq(wp("Design v2"))
  end
end
