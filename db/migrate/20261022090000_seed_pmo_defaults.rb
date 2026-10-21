class SeedPmoDefaults < ActiveRecord::Migration[8.1]
  # What a new installation needs to behave like the PMO production setup. Everything here only adds what is missing,
  # so it is harmless on a system that already has it, and the company defaults (language, working week, security) are
  # applied only while the application title is still OpenProject's own, i.e. on a brand new installation.
  #
  #  * the global role "Project Manager (Global)": every new account gets it (see Users::DefaultGlobalRole), it is what
  #    lets people create projects
  #  * the project attributes the PMO pages read: Client, Account Manager, O&D
  #  * the person who creates a project becomes its Project Manager
  PROJECT_ATTRIBUTES = [["Client", "list"], ["Account Manager", "string"], ["O&D", "string"]].freeze

  COMPANY_SETTINGS = {
    "app_title" => "QDS PMO",
    "welcome_title" => "Welcome to QDS PMO Application",
    "costs_currency" => "QAR",
    "working_days" => [1, 2, 3, 4, 7], # Monday to Thursday and Sunday
    "available_languages" => %w[en ar],
    "login_required" => true,
    "work_package_done_ratio" => "field",
    "percent_complete_on_status_closed" => "set_100p",
    "total_percent_complete_mode" => "work_weighted_average",
    "password_min_length" => 10,
    "password_active_rules" => %w[lowercase uppercase numeric special]
  }.freeze

  def up
    guarded("global role") { create_global_project_manager_role }
    guarded("project attributes") { create_project_attributes }
    return unless Setting.app_title.blank? || Setting.app_title == "OpenProject"

    guarded("company settings") { apply_company_settings }
    guarded("new project role") { make_project_manager_the_creator_role }
  end

  def down; end

  private

  def guarded(what)
    yield
  rescue StandardError => e
    say "#{what}: skipped (#{e.message})"
  end

  def create_global_project_manager_role
    role = GlobalRole.find_by(name: "Project Manager (Global)") || GlobalRole.create!(name: "Project Manager (Global)")
    role.add_permission!(:add_project) unless role.permissions.include?(:add_project)
  end

  def create_project_attributes
    section = ProjectCustomFieldSection.find_by(name: "Project attributes") || ProjectCustomFieldSection.first
    PROJECT_ATTRIBUTES.each_with_index do |(name, format), index|
      next if ProjectCustomField.exists?(name:)

      field = ProjectCustomField.new(name:, field_format: format, is_required: false, is_for_all: true, is_filter: true,
                                     searchable: true, editable: true, position: index + 1)
      field.custom_field_section = section if section
      field.custom_options.build(value: "Internal") if format == "list"
      field.save!
    end
  end

  def apply_company_settings
    COMPANY_SETTINGS.each do |name, value|
      Setting[name] = value
    rescue StandardError => e
      say "setting #{name}: skipped (#{e.message})"
    end
  end

  def make_project_manager_the_creator_role
    role = ProjectRole.find_by(name: "Project Manager")
    Setting.new_project_user_role_id = role.id if role
  end
end
