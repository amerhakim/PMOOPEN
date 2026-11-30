require "spec_helper"

RSpec.describe PaymentTerms::ManagerField do
  shared_let(:admin) { create(:admin) }
  shared_let(:project_manager_role) { create(:project_role, name: "Project Manager") }
  shared_let(:program_manager_role) { create(:project_role, name: "Program Manager") }
  shared_let(:project) { create(:project) }
  shared_let(:person) { create(:user) }
  shared_let(:field) do
    create(:project_custom_field, name: "Project Manager", field_format: "user", multi_value: true, is_for_all: true)
      .tap { |f| f.update!(role_id: project_manager_role.id) }
  end

  def in_field?(user)
    CustomValue.where(customized: project, custom_field: field, value: user.id.to_s).exists?
  end

  def member
    Member.find_by(project:, principal: person)
  end

  it "puts a person who is given the Program Manager role into the field, and takes them out when they lose it" do
    create(:member, project:, principal: person, roles: [program_manager_role])
    expect(in_field?(person)).to be(true)

    member.destroy
    expect(in_field?(person)).to be(false)
  end

  it "keeps a Program Manager in the field when only the Project Manager role is taken away" do
    create(:member, project:, principal: person, roles: [project_manager_role, program_manager_role])
    expect(in_field?(person)).to be(true)

    Members::UpdateService.new(user: admin, model: member, contract_class: EmptyContract).call(role_ids: [program_manager_role.id])
    expect(in_field?(person)).to be(true)
  end

  it "does not put a person with another role into the field" do
    create(:member, project:, principal: person, roles: [create(:project_role)])
    expect(in_field?(person)).to be(false)
  end

  it "removes both manager roles from somebody who is taken out of the field" do
    create(:member, project:, principal: person, roles: [project_manager_role, program_manager_role])
    CustomValue.create!(customized: project, custom_field: field, value: person.id.to_s) unless in_field?(person)

    result = Projects::UpdateService.new(user: admin, model: project.reload).call("custom_field_#{field.id}" => [])

    expect(result).to be_success
    expect(member).to be_nil
    expect(in_field?(person)).to be(false)
  end

  it "gives the Project Manager role to somebody who is put into the field" do
    result = Projects::UpdateService.new(user: admin, model: project.reload).call("custom_field_#{field.id}" => [person.id.to_s])

    expect(result).to be_success
    expect(member.roles).to contain_exactly(project_manager_role)
  end
end
