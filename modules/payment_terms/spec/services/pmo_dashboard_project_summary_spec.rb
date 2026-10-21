require "spec_helper"

RSpec.describe PmoDashboard::ProjectSummary do
  shared_let(:project) { create(:project) }

  it "reports Actual as the work-weighted % complete of the real tasks, not an average of the phase rows" do
    parent = create(:work_package, project:, subject: "Whole project", estimated_hours: nil)
    create(:work_package, project:, parent:, estimated_hours: 10, remaining_hours: 0, done_ratio: 100)
    create(:work_package, project:, parent:, estimated_hours: 30, remaining_hours: 30, done_ratio: 0)

    expect(described_class.new(project).call[:actual_completion_percent]).to eq(25)
  end

  it "is 0 when nothing has an estimate and there is nothing to average" do
    expect(described_class.new(project).call[:actual_completion_percent]).to eq(0)
  end
end
