require "spec_helper"

RSpec.describe Users::DefaultGlobalRole do
  let!(:role) { create(:global_role, name: "Project Manager (Global)", permissions: %i[add_project]) }

  it "gives a new account the global role, so it may create projects" do
    user = create(:user)

    expect(Member.where(project_id: nil, user_id: user.id).flat_map { |m| m.roles.map(&:name) }).to eq(["Project Manager (Global)"])
    expect(user.allowed_globally?(:add_project)).to be(true)
  end

  it "does not give it to an account that already has a global role" do
    user = create(:user)
    other = create(:global_role, name: "Other global", permissions: [])
    Member.where(project_id: nil, user_id: user.id).destroy_all
    Member.create!(user:, project: nil, roles: [other])

    expect(described_class.grant(user)).to be(false)
    expect(Member.where(project_id: nil, user_id: user.id).count).to eq(1)
  end

  it "does nothing for the anonymous, system and deleted-user accounts" do
    expect(described_class.grant(User.system)).to be(false)
    expect(described_class.grant(User.anonymous)).to be(false)
    expect(Member.where(project_id: nil, user_id: User.system.id)).to be_empty
  end

  it "does nothing when the role does not exist, and does not stop the account from being created" do
    role.destroy

    expect { create(:user) }.not_to raise_error
    expect(Member.where(project_id: nil)).to be_empty
  end

  it "never gives it twice" do
    user = create(:user)

    expect(described_class.grant(user)).to be(false)
    expect(Member.where(project_id: nil, user_id: user.id).count).to eq(1)
  end
end
