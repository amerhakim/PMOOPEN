require "spec_helper"

RSpec.describe WorkPackages::StatusFromProgress do
  shared_let(:project) { create(:project) }
  shared_let(:new_status) { Status.find_by(name: "New") || create(:status, name: "New") }
  shared_let(:progress) { Status.find_by(name: "In progress") || create(:status, name: "In progress") }
  shared_let(:closed) { Status.find_by(name: "Completed") || create(:status, name: "Completed", is_closed: true) }
  shared_let(:on_hold) { Status.find_by(name: "On hold") || create(:status, name: "On hold") }
  shared_let(:task) { Type.find_by(name: "Task") || create(:type, name: "Task") }

  def wp(**attrs) = create(:work_package, project:, type: task, status: new_status, **attrs)

  it "follows the % complete: 100 is Completed, some progress is In progress, 0 is New" do
    item = wp(done_ratio: 0)
    expect(item.status).to eq(new_status)

    item.update!(done_ratio: 40)
    expect(item.reload.status).to eq(progress)

    item.update!(done_ratio: 100)
    expect(item.reload.status).to eq(closed)

    item.update!(done_ratio: 0)
    expect(item.reload.status).to eq(new_status)
  end

  it "starts In progress when a work package is created with a % already" do
    expect(wp(done_ratio: 30).status).to eq(progress)
  end

  it "leaves On hold alone when the % changes" do
    item = wp(done_ratio: 0, status: on_hold)
    item.update!(done_ratio: 50)
    expect(item.reload.status).to eq(on_hold)
  end

  it "does not override a status chosen in the same save" do
    item = wp(done_ratio: 10)
    item.update!(done_ratio: 50, status: closed)
    expect(item.reload.status).to eq(closed)
  end

  it "does not touch RAID work packages" do
    risk = Type.find_by(name: "Risk") || create(:type, name: "Risk")
    item = create(:work_package, project:, type: risk, status: new_status, done_ratio: 50)
    expect(item.reload.status).to eq(new_status)
  end

  it "does nothing when only something else changes" do
    item = wp(done_ratio: 50)
    item.update!(status: new_status)
    item.update!(subject: "renamed")
    expect(item.reload.status).to eq(new_status)
  end
end
