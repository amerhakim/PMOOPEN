require "spec_helper"

RSpec.describe MsProjectImportJob do
  let(:user) { create(:admin) }
  let(:task_type) { create(:type, name: "Task") }
  let(:milestone_type) { create(:type, name: "Milestone") }
  let(:summary_type) { create(:type, name: "Summary task") }
  let(:project) { create(:project, types: [task_type, milestone_type, summary_type]) }
  let(:files) { {} }

  let(:version1) do
    { tasks: [task(1, "Phase", summary: true), task(2, "Design", parent: 1), task(3, "Build", parent: 1), task(4, "Test", parent: 1)] }
  end
  let(:version2) do
    { tasks: [task(1, "Phase", summary: true), task(2, "Design", parent: 1, percent: 60.0), task(3, "Build", parent: 1),
              task(4, "Test", parent: 1), task(5, "Deploy", parent: 1)] }
  end
  let(:another_plan) do
    { tasks: [task(1, "Kitchen", summary: true), task(2, "Order cabinets", parent: 1), task(3, "Fit sink", parent: 1),
              task(4, "Paint walls", parent: 1)] }
  end

  before do
    create(:default_status)
    create(:default_priority)
    allow(Setting).to receive(:work_package_done_ratio).and_return("field")
    allow_any_instance_of(MsProjectImport::Import).to receive(:attachments) do |import|
      [instance_double(Attachment, diskfile: files.fetch(import.id))]
    end
  end

  def task(uid, name, parent: nil, percent: 0.0, summary: false)
    { unique_id: uid, name:, parent_task_unique_id: parent, start: "2026-01-05T08:00:00.0", finish: "2026-01-09T17:00:00.0",
      percent_complete: percent, summary:, milestone: false, predecessors: [] }
  end

  # uploads `parsed` as a file called `filename` and runs the import
  def upload(filename, parsed)
    import = MsProjectImport::Import.create!(project:, user:, original_filename: filename)
    file = Tempfile.new(["plan", ".mpp"])
    files[import.id] = file
    allow(MsProjectImport::ParseService).to receive(:new).with(file.path).and_return(instance_double(MsProjectImport::ParseService, call: parsed))
    described_class.perform_now(ms_project_import: import, user:)
    import.reload
  end

  def wp(name) = WorkPackage.find_by(project:, subject: name)

  it "builds the plan the first time" do
    import = upload("plan.mpp", version1)

    expect(WorkPackage.where(project:).count).to eq(4)
    expect(import.plan_key).to eq("plan.mpp")
  end

  it "updates the plan when the same file name is uploaded again" do
    upload("plan.mpp", version1)
    import = upload("plan.mpp", version2)

    expect(WorkPackage.where(project:).count).to eq(5)
    expect(wp("Design").done_ratio).to eq(60)
    expect(import.sync_summary).to include("1 tasks added")
  end

  it "updates the plan, and does not add a second one, when the file comes back under another name" do
    upload("plan.mpp", version1)
    import = upload("plan (1).mpp", version2)

    expect(WorkPackage.where(project:).count).to eq(5)
    expect(WorkPackage.where(project:, subject: "Phase").count).to eq(1)
    expect(wp("Design").done_ratio).to eq(60)
    expect(wp("Deploy").parent).to eq(wp("Phase"))
    expect(import.plan_key).to eq("plan.mpp")
    expect(import.sync_summary).to include("new version of the plan imported earlier as \"plan.mpp\"")
    expect(MsProjectImport::TaskLink.where(project:).distinct.pluck(:source_filename)).to eq(["plan.mpp"])
  end

  it "keeps following the plan through several names" do
    upload("plan.mpp", version1)
    upload("plan (1).mpp", version2)
    upload("plan final.mpp", version1)

    expect(WorkPackage.where(project:).count).to eq(4)
    expect(wp("Deploy")).to be_nil
    expect(MsProjectImport::Import.where(project:).pluck(:plan_key).uniq).to eq(["plan.mpp"])
  end

  it "adds a different plan as a plan of its own and says so" do
    upload("plan.mpp", version1)
    import = upload("kitchen.mpp", another_plan)

    expect(WorkPackage.where(project:).count).to eq(8)
    expect(import.plan_key).to eq("kitchen.mpp")
    expect(import.sync_summary).to include("added as a separate plan")
    expect(wp("Design")).to be_present
  end
end
