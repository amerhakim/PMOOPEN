require "spec_helper"

RSpec.describe "percentageDone of a task with sub-tasks" do
  let(:project) { create(:project) }
  let(:user) { create(:admin) }
  let(:status) { create(:status) }
  let(:type) { create(:type_task) }
  let(:priority) { create(:priority) }

  def task(subject, parent: nil, duration: nil, done: nil)
    create(:work_package, project:, type:, status:, priority:, author: user, subject:, parent:, duration:, done_ratio: done,
                          start_date: Date.new(2026, 11, 2), due_date: duration ? Date.new(2026, 11, 2) + (duration - 1) : nil)
  end

  it "shows the total of everything below it, and a task without sub-tasks shows its own" do
    summary = task("Project")
    done = task("Done", parent: summary, duration: 2, done: 100)
    task("Open", parent: summary, duration: 8)
    MsProjectImport::ProgressRebuild.call

    render = ->(wp) { JSON.parse(API::V3::WorkPackages::WorkPackageRepresenter.create(wp.reload, current_user: user, embed_links: false).to_json) }

    expect(render.call(summary)["percentageDone"]).to eq(20)
    expect(render.call(summary)["derivedPercentageDone"]).to eq(20)
    expect(render.call(done)["percentageDone"]).to eq(100)
  end
end
