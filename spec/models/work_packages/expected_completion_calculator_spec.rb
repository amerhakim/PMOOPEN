# frozen_string_literal: true

require "spec_helper"

RSpec.describe WorkPackages::ExpectedCompletionCalculator do
  # Mon 2 Nov 2026 .. Fri 6 Nov, Mon 9 Nov .. Fri 13 Nov; the default working week is Monday to Friday.
  let(:type) { create(:type) }
  let(:milestone_type) { create(:type, is_milestone: true) }
  let(:project) { create(:project, types: [type, milestone_type]) }

  before { allow(Setting).to receive(:working_days).and_return([1, 2, 3, 4, 5]) }

  def task(start, due, parent: nil, type: self.type, **attrs)
    create(:work_package, project:, type:, parent:, start_date: start, due_date: due, **attrs)
  end

  def calculator(today)
    described_class.new(today: Date.parse(today))
  end

  describe "#percent_for_span" do
    it "counts the working days that have passed" do
      expect(calculator("2026-11-04").percent_for_span(Date.new(2026, 11, 2), Date.new(2026, 11, 6))).to eq(60)
    end

    it "does not move forward over a weekend" do
      expect(calculator("2026-11-07").percent_for_span(Date.new(2026, 11, 6), Date.new(2026, 11, 9))).to eq(50)
    end

    it "does not count a non-working day" do
      NonWorkingDay.create!(date: Date.new(2026, 11, 4), name: "Holiday")

      expect(calculator("2026-11-04").percent_for_span(Date.new(2026, 11, 2), Date.new(2026, 11, 6))).to eq(50)
    end

    it "is 0 before the start and 100 once the due date has passed" do
      expect(calculator("2026-11-01").percent_for_span(Date.new(2026, 11, 2), Date.new(2026, 11, 6))).to eq(0)
      expect(calculator("2026-11-06").percent_for_span(Date.new(2026, 11, 2), Date.new(2026, 11, 6))).to eq(100)
    end

    it "follows the instance's working week (Sunday to Thursday)" do
      allow(Setting).to receive(:working_days).and_return([7, 1, 2, 3, 4])

      expect(calculator("2026-11-03").percent_for_span(Date.new(2026, 11, 1), Date.new(2026, 11, 5))).to eq(60)
      # Sun 1 .. Mon 9 Nov holds 7 working days (Fri 6 and Sat 7 are off); by Fri 6 Nov five have passed.
      expect(calculator("2026-11-06").percent_for_span(Date.new(2026, 11, 1), Date.new(2026, 11, 9))).to eq(71)
    end

    it "is nil without dates" do
      expect(calculator("2026-11-04").percent_for_span(nil, Date.new(2026, 11, 6))).to be_nil
    end
  end

  describe "#for_work_package" do
    it "averages the real tasks of a summary by their length, not by the summary's overall date range" do
      parent = task(Date.new(2026, 11, 2), Date.new(2026, 12, 4))
      task(Date.new(2026, 11, 2), Date.new(2026, 11, 6), parent:)  # 5 working days, finished
      task(Date.new(2026, 11, 9), Date.new(2026, 12, 4), parent:)   # 20 working days, not started

      # 5 of 25 working days are done. The old "today inside the summary's date range" gave 4 / 32 = 13%.
      expect(calculator("2026-11-06").for_work_package(parent.reload)).to eq(20)
    end

    it "goes through the leaf tasks of nested summaries and ignores milestones" do
      parent = task(Date.new(2026, 11, 2), Date.new(2026, 11, 13))
      sub = task(Date.new(2026, 11, 2), Date.new(2026, 11, 6), parent:)
      task(Date.new(2026, 11, 2), Date.new(2026, 11, 6), parent: sub)
      task(Date.new(2026, 11, 9), Date.new(2026, 11, 13), parent:)
      task(Date.new(2026, 11, 13), Date.new(2026, 11, 13), parent:, type: milestone_type)

      expect(calculator("2026-11-06").for_work_package(parent.reload)).to eq(50)
    end

    it "is nil when nothing under the work package has dates" do
      parent = create(:work_package, project:, type:)
      create(:work_package, project:, type:, parent:)

      expect(calculator("2026-11-06").for_work_package(parent.reload)).to be_nil
    end
  end
end

RSpec.describe WorkPackages::ExpectedCompletion do
  let(:project) { create(:project) }

  before { allow(Setting).to receive(:working_days).and_return([1, 2, 3, 4, 5]) }

  it "is the working-day progress of a leaf and the length-weighted progress of a parent" do
    travel_to(Time.zone.local(2026, 11, 6, 12)) do
      parent = create(:work_package, project:, start_date: Date.new(2026, 11, 2), due_date: Date.new(2026, 11, 13))
      done = create(:work_package, project:, parent:, start_date: Date.new(2026, 11, 2), due_date: Date.new(2026, 11, 6))
      create(:work_package, project:, parent:, start_date: Date.new(2026, 11, 9), due_date: Date.new(2026, 11, 13))

      expect(done.reload.expected_completion).to eq(100)
      expect(parent.reload.expected_completion).to eq(50)
    end
  end
end
