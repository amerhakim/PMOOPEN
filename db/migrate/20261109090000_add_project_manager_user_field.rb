class AddProjectManagerUserField < ActiveRecord::Migration[8.1]
  # "Project Manager" in the project attributes becomes a field of people that gives the Project Manager role: pick one or
  # several users there and they get that role on the project, take one away and the role goes with it (this is OpenProject's
  # own "role assignment" of a user attribute). The old list field stays, renamed "Project Manager (old)", with its values.
  # The new field starts with the people who already hold the role on each project, so it matches what is there today.
  ROLE_NAME = "Project Manager".freeze
  ROLE_NAMES = ["Project Manager", "Program Manager"].freeze

  # The section adds a new field to its order after the save has committed; outside one big transaction that happens before
  # the order is put right below, not after it.
  disable_ddl_transaction!

  def up
    role = ProjectRole.find_by(name: ROLE_NAME)
    return if role.nil?
    return if ProjectCustomField.exists?(name: ROLE_NAME, field_format: "user")

    old = ProjectCustomField.find_by(name: ROLE_NAME)
    old_position = old&.position
    section_id = old&.custom_field_section_id || ProjectCustomFieldSection.order(:position).pick(:id)
    old&.update_columns(name: "#{ROLE_NAME} (old)")

    field = ProjectCustomField.new(name: ROLE_NAME, field_format: "user", multi_value: true, is_for_all: true, is_required: false,
                                   custom_field_section_id: section_id)
    field.role_id = role.id
    field.save!

    if old_position
      execute <<~SQL.squish
        UPDATE custom_fields SET position = position + 1
        WHERE type = 'ProjectCustomField' AND custom_field_section_id = #{section_id.to_i}
          AND position >= #{old_position.to_i} AND id <> #{field.id.to_i}
      SQL
      field.update_columns(position: old_position)
    end

    # the section shows its attributes in the order it keeps: the new field goes where the old one was
    section = ProjectCustomFieldSection.find_by(id: section_id)
    if section && old
      order = Array(section.attribute_order).map(&:to_s) - ["cf_#{field.id}"]
      at = order.index("cf_#{old.id}") || order.size
      order.insert(at, "cf_#{field.id}")
      section.update_columns(attribute_order: order)
    end

    # who holds the Project Manager or the Program Manager role today (people, not groups), one value per person and project
    manager_role_ids = ProjectRole.where(name: ROLE_NAMES).pluck(:id)
    execute <<~SQL.squish
      INSERT INTO custom_values (customized_type, customized_id, custom_field_id, value)
      SELECT DISTINCT 'Project', m.project_id, #{field.id.to_i}, m.user_id::text
      FROM members m
      JOIN member_roles mr ON mr.member_id = m.id AND mr.role_id IN (#{manager_role_ids.map(&:to_i).join(', ')})
      JOIN users u ON u.id = m.user_id AND u.type = 'User'
      JOIN projects p ON p.id = m.project_id
    SQL
  end

  def down
    field = ProjectCustomField.find_by(name: ROLE_NAME, field_format: "user")
    return if field.nil?

    CustomValue.where(custom_field_id: field.id).delete_all
    field.destroy
    ProjectCustomFieldSection.find_each do |section|
      section.update_columns(attribute_order: Array(section.attribute_order).map(&:to_s) - ["cf_#{field.id}"])
    end
    ProjectCustomField.where(name: "#{ROLE_NAME} (old)").update_all(name: ROLE_NAME)
  end
end
