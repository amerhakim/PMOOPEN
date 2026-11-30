module PaymentTerms
  module ManagerField
    # A Project Manager or Program Manager role given to somebody, or taken from them (on the Members page, through a group,
    # anywhere): the "Project Manager" field of the project follows.
    #
    # Taking a role away: OpenProject itself clears the field for the role the field assigns (Project Manager) in
    # MemberRole#cleanup_associated_custom_values. This module is prepended so that, right after that, the field is put
    # right again from the roles the person still holds (a Program Manager keeps their place in the field).
    module MemberRolePatch
      extend ActiveSupport::Concern

      prepended do
        before_destroy :remember_manager_field_target
        after_commit :refresh_manager_field, on: :create
      end

      private

      def cleanup_associated_custom_values
        super
        refresh_manager_field
      end

      def remember_manager_field_target
        @manager_field_target = [member&.project_id, member&.user_id]
      end

      def refresh_manager_field
        return unless PaymentTerms::ManagerField.role_ids.include?(role_id)

        project_id, user_id = @manager_field_target || [member&.project_id, member&.user_id]
        PaymentTerms::ManagerField.refresh(project_id:, user_id:)
      rescue StandardError => e
        # the member change itself must never fail because of this
        Rails.logger.error("Project Manager field not refreshed: #{e.class}: #{e.message}")
      end
    end
  end
end
