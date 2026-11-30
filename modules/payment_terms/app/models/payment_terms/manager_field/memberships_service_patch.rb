module PaymentTerms
  module ManagerField
    # Taking somebody out of the "Project Manager" field: OpenProject removes the Project Manager role; this removes their
    # Program Manager role too, so they are not left a manager through the other role.
    module MembershipsServicePatch
      private

      def perform
        removed = Array.wrap(params[:old_value]) - Array.wrap(params[:new_value])
        drop_program_manager_role(removed) if removed.present? && PaymentTerms::ManagerField.field?(custom_field)

        super
      end

      def drop_program_manager_role(user_ids)
        role_id = PaymentTerms::ManagerField.program_manager_role_id
        return if role_id.nil?

        Principal.where(id: user_ids).find_each do |removed_user|
          member = project.member_principals.find_by(principal: removed_user)
          next unless member&.role_ids&.include?(role_id)

          remaining = member.role_ids - [role_id]
          service = remaining.empty? ? Members::DeleteService.new(user:, model: member, contract_class: EmptyContract) : Members::UpdateService.new(user:, model: member, contract_class: EmptyContract)
          remaining.empty? ? service.call : service.call(role_ids: remaining)
        end
      end
    end
  end
end
