require "spec_helper"

RSpec.describe Projects::ManagedArchived do
  let(:user) { create(:user) }
  let(:manager_role) { create(:project_role, name: "Project Manager") }
  let(:member_role) { create(:project_role, name: "Member") }

  let!(:managed_archived) { create(:project, active: false, members: { user => manager_role }) }
  let!(:managed_active) { create(:project, active: true, members: { user => manager_role }) }
  let!(:member_archived) { create(:project, active: false, members: { user => member_role }) }
  let!(:foreign_archived) { create(:project, active: false) }

  it "is the archived projects the user is project manager of, nothing else" do
    expect(described_class.scope(user)).to contain_exactly(managed_archived)
  end

  it "says who manages a given archived project" do
    expect(described_class.manages?(user, managed_archived)).to be(true)
    expect(described_class.manages?(user, member_archived)).to be(false)
    expect(described_class.manages?(user, foreign_archived)).to be(false)
    expect(described_class.manages?(user, managed_active)).to be(false)
  end

  it "is empty for anonymous users" do
    expect(described_class.scope(User.anonymous)).to be_empty
  end

  describe "the project list" do
    it "lists the managed archived project for its manager, not for other users" do
      User.current = user
      expect(ProjectQuery.new.send(:default_scope)).to include(managed_archived)
      expect(ProjectQuery.new.send(:default_scope)).not_to include(foreign_archived, member_archived)
    end
  end

  describe "unarchiving" do
    it "is allowed for the manager and refused for a plain member" do
      expect(Projects::UnarchiveContract.new(managed_archived, user)).to be_valid
      expect(Projects::UnarchiveContract.new(member_archived, user)).not_to be_valid
    end
  end
end
