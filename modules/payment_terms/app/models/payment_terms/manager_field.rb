module PaymentTerms
  # The "Project Manager" attribute of a project is a field of people (see db/migrate/*_add_project_manager_user_field.rb).
  # Picking someone there gives them the Project Manager role (OpenProject does that itself); this keeps the other way round
  # and the Program Manager role in step with it: whoever holds the Project Manager OR the Program Manager role on a project
  # is in the field, and whoever is taken out of the field loses both roles.
  module ManagerField
    NAME = "Project Manager".freeze
    ROLE_NAMES = ["Project Manager", "Program Manager"].freeze

    module_function

    def field
      ProjectCustomField.find_by(name: NAME, field_format: "user")
    end

    def field?(custom_field)
      custom_field.present? && custom_field.field_format == "user" && custom_field.name == NAME
    end

    def role_ids
      ProjectRole.where(name: ROLE_NAMES).distinct.pluck(:id)
    end

    def program_manager_role_id
      ProjectRole.where(name: "Program Manager").distinct.pick(:id)
    end

    # Puts the field right for one person on one project, from the roles they hold there now.
    def refresh(project_id:, user_id:)
      custom_field = field
      return if custom_field.nil? || project_id.blank? || user_id.blank?

      holds_a_manager_role = Member.joins(:roles).where(project_id:, user_id:, roles: { id: role_ids }).exists?
      values = CustomValue.where(customized_type: "Project", customized_id: project_id, custom_field_id: custom_field.id, value: user_id.to_s)

      if holds_a_manager_role
        return if values.exists?

        CustomValue.insert_all([{ customized_type: "Project", customized_id: project_id, custom_field_id: custom_field.id, value: user_id.to_s }])
      else
        values.delete_all
      end
    end
  end
end
