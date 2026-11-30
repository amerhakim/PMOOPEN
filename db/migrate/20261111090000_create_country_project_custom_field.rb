class CreateCountryProjectCustomField < ActiveRecord::Migration[8.1]
  # "Country" becomes a project attribute (a drop-down), shown on the project's Overview with the Project Manager and the
  # dates. The list starts with Qatar, Saudi Arabia and Kuwait, then the other Gulf Cooperation Council countries, then
  # every other country in alphabetical order; the order of the options is the order of the drop-down everywhere.
  # No project gets a value: the countries are filled in project by project.
  FIRST = ["Qatar", "Saudi Arabia", "Kuwait", "United Arab Emirates", "Bahrain", "Oman"].freeze
  OTHERS = [
    "Afghanistan", "Albania", "Algeria", "Andorra", "Angola", "Antigua and Barbuda", "Argentina", "Armenia", "Australia", "Austria",
    "Azerbaijan", "Bahamas", "Bangladesh", "Barbados", "Belarus", "Belgium", "Belize", "Benin", "Bhutan", "Bolivia",
    "Bosnia and Herzegovina", "Botswana", "Brazil", "Brunei", "Bulgaria", "Burkina Faso", "Burundi", "Cabo Verde", "Cambodia",
    "Cameroon", "Canada", "Central African Republic", "Chad", "Chile", "China", "Colombia", "Comoros", "Congo",
    "Costa Rica", "Cote d'Ivoire", "Croatia", "Cuba", "Cyprus", "Czechia", "Democratic Republic of the Congo", "Denmark",
    "Djibouti", "Dominica", "Dominican Republic", "Ecuador", "Egypt", "El Salvador", "Equatorial Guinea", "Eritrea", "Estonia",
    "Eswatini", "Ethiopia", "Fiji", "Finland", "France", "Gabon", "Gambia", "Georgia", "Germany", "Ghana", "Greece", "Grenada",
    "Guatemala", "Guinea", "Guinea-Bissau", "Guyana", "Haiti", "Honduras", "Hungary", "Iceland", "India", "Indonesia", "Iran",
    "Iraq", "Ireland", "Italy", "Jamaica", "Japan", "Jordan", "Kazakhstan", "Kenya", "Kiribati", "Kyrgyzstan", "Laos", "Latvia",
    "Lebanon", "Lesotho", "Liberia", "Libya", "Liechtenstein", "Lithuania", "Luxembourg", "Madagascar", "Malawi", "Malaysia",
    "Maldives", "Mali", "Malta", "Marshall Islands", "Mauritania", "Mauritius", "Mexico", "Micronesia", "Moldova", "Monaco",
    "Mongolia", "Montenegro", "Morocco", "Mozambique", "Myanmar", "Namibia", "Nauru", "Nepal", "Netherlands", "New Zealand",
    "Nicaragua", "Niger", "Nigeria", "North Korea", "North Macedonia", "Norway", "Pakistan", "Palau", "Palestine", "Panama",
    "Papua New Guinea", "Paraguay", "Peru", "Philippines", "Poland", "Portugal", "Romania", "Russia", "Rwanda",
    "Saint Kitts and Nevis", "Saint Lucia", "Saint Vincent and the Grenadines", "Samoa", "San Marino", "Sao Tome and Principe",
    "Senegal", "Serbia", "Seychelles", "Sierra Leone", "Singapore", "Slovakia", "Slovenia", "Solomon Islands", "Somalia",
    "South Africa", "South Korea", "South Sudan", "Spain", "Sri Lanka", "Sudan", "Suriname", "Sweden", "Switzerland", "Syria",
    "Taiwan", "Tajikistan", "Tanzania", "Thailand", "Timor-Leste", "Togo", "Tonga", "Trinidad and Tobago", "Tunisia", "Turkey",
    "Turkmenistan", "Tuvalu", "Uganda", "Ukraine", "United Kingdom", "United States", "Uruguay", "Uzbekistan", "Vanuatu",
    "Vatican City", "Venezuela", "Vietnam", "Yemen", "Zambia", "Zimbabwe"
  ].freeze

  # The section adds a new field to its order after the save has committed; outside one big transaction that happens before
  # the order is put right below, not after it.
  disable_ddl_transaction!

  def up
    return if ProjectCustomField.exists?(name: "Country")

    manager = ProjectCustomField.find_by(name: "Project Manager", field_format: "user")
    section_id = manager&.custom_field_section_id || ProjectCustomFieldSection.find_by(name: "Project attributes")&.id ||
                 ProjectCustomFieldSection.order(:position).pick(:id)
    return if section_id.nil?

    field = ProjectCustomField.new(name: "Country", field_format: "list", multi_value: false, is_for_all: true, is_required: false,
                                   is_filter: true, searchable: true, custom_field_section_id: section_id)
    (FIRST + OTHERS).each_with_index { |name, i| field.custom_options.build(value: name, position: i + 1) }
    field.save!

    # right after the Project Manager, in the field order and in what the section shows
    return unless manager

    execute <<~SQL.squish
      UPDATE custom_fields SET position = position + 1
      WHERE type = 'ProjectCustomField' AND custom_field_section_id = #{section_id.to_i}
        AND position > #{manager.position.to_i} AND id <> #{field.id.to_i}
    SQL
    field.update_columns(position: manager.position.to_i + 1)
    section = ProjectCustomFieldSection.find_by(id: section_id)
    if section
      order = Array(section.attribute_order).map(&:to_s) - ["cf_#{field.id}"]
      at = (order.index("cf_#{manager.id}") || (order.size - 1)) + 1
      order.insert(at, "cf_#{field.id}")
      section.update_columns(attribute_order: order)
    end
  end

  def down
    field = ProjectCustomField.find_by(name: "Country", field_format: "list")
    return if field.nil?

    field.destroy
    ProjectCustomFieldSection.find_each do |section|
      section.update_columns(attribute_order: Array(section.attribute_order).map(&:to_s) - ["cf_#{field.id}"])
    end
  end
end
