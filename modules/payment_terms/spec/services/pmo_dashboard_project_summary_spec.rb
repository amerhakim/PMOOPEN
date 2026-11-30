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

  it "reports Expected like MS Project: working days, weighted by the length of each real task" do
    allow(Setting).to receive(:working_days).and_return([1, 2, 3, 4, 5])
    travel_to(Time.zone.local(2026, 11, 6, 12)) do
      parent = create(:work_package, project:, subject: "Whole project")
      create(:work_package, project:, parent:, start_date: Date.new(2026, 11, 2), due_date: Date.new(2026, 11, 6))
      create(:work_package, project:, parent:, start_date: Date.new(2026, 11, 9), due_date: Date.new(2026, 12, 4))

      # 5 of 25 working days. Today's position inside the project's overall date range would say 4 / 32 = 13%.
      expect(described_class.new(project).call[:expected_completion_percent]).to eq(20)
    end
  end
end
