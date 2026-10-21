require "spec_helper"

RSpec.describe RaidLog::WorkPackageAnalyzer do
  before { RaidLog::TypesAndFieldsSeeder.call }

  let(:task_type) { create(:type, name: "Task") }
  let(:project) { create(:project, types: [task_type] + RaidLog::LogTypeFields.type_names.map { |n| Type.find_by!(name: n) }) }
  let(:open_status) { create(:status, is_closed: false) }
  let(:today) { Date.new(2026, 10, 11) }
  let(:analyzer) { described_class.new(project, today:) }

  def make(subject, **attrs)
    create(:work_package, project:, type: task_type, status: open_status, subject:, **attrs)
  end

  it "reports nothing for a project without work packages" do
    expect(analyzer.call).to eq([])
  end

  it "drafts an issue for overdue tasks, naming them and how late they are" do
    make("Late one", start_date: today - 30, due_date: today - 10, done_ratio: 20)
    drafts = analyzer.call

    issue = drafts.find { |d| d.type_name == "Issue" }
    expect(issue.subject).to eq("1 task past the due date")
    expect(issue.description).to include("Late one").and include("10 days late")
    expect(issue.fields["Issue Type"]).to eq("Schedule")
  end

  it "drafts a risk for tasks that follow an overdue task" do
    late = make("Predecessor", start_date: today - 30, due_date: today - 5)
    after = make("Successor", start_date: today - 4, due_date: today + 10)
    Relation.create!(from: after, to: late, relation_type: "follows")

    risk = analyzer.call.find { |d| d.subject.include?("dependent task") }
    expect(risk.type_name).to eq("Risk")
    expect(risk.description).to include("Successor")
  end

  it "drafts actions for unassigned and undated tasks" do
    make("Nobody owns this", start_date: today, due_date: today + 5)
    make("No dates")

    subjects = analyzer.call.select { |d| d.type_name == "Action" }.map(&:subject)
    expect(subjects).to include(a_string_matching(/unassigned/), a_string_matching(/undated/))
  end

  it "ignores closed work and the RAID entries themselves" do
    closed = create(:status, is_closed: true)
    create(:work_package, project:, type: task_type, status: closed, due_date: today - 30, subject: "Done long ago")
    create(:work_package, project:, type: Type.find_by!(name: "Risk"), status: open_status, due_date: today - 30,
                          subject: "A risk")

    expect(analyzer.call).to eq([])
  end

  it "turns the drafts into reviewable entries through the service, without saving anything" do
    make("Late one", start_date: today - 30, due_date: today - 10)
    allow(Date).to receive(:current).and_return(today)

    result = RaidLog::AnalyzeEntriesService.new(project:).call

    expect(result).to be_success
    expect(result.result[:entries].map { |e| e[:type_name] }).to include("Issue")
    expect(WorkPackage.where(project:, type: Type.find_by!(name: "Issue")).count).to eq(0)
  end
end
