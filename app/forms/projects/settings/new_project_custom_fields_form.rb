module Projects
  module Settings
    # The custom fields of the "new project" form. Same as the settings form, plus a "New client" box under the
    # Client list: a client that is not in the list is typed there and added while the project is created
    # (see ProjectsController#add_new_client).
    class NewProjectCustomFieldsForm < CustomFieldsForm
      # a subclass does not inherit the form block of its parent
      form do |f|
        render_custom_fields(form: f)
      end

      def render_custom_field(form:, custom_field:)
        super
        return unless client_list?(custom_field)

        form.text_field(
          name: :new_client_name,
          label: I18n.t("projects.new_client.label"),
          caption: I18n.t("projects.new_client.caption"),
          scope_name_to_model: false,
          required: false,
          input_width: :large
        )
      end

      private

      def client_list?(custom_field)
        custom_field.field_format == "list" && custom_field.name == Projects::NewClientOption::FIELD_NAME
      end
    end
  end
end
