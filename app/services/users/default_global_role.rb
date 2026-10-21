module Users
  # Every new account gets the global role that lets it create projects ("Project Manager (Global)": the
  # permission to create a project is a global one, so it has to come from a global role). The role can be
  # taken away from a person afterwards (Administration > Users > Global roles). Nothing happens when the
  # role does not exist, and a problem here never stops an account from being created.
  class DefaultGlobalRole
    ROLE_NAME = "Project Manager (Global)".freeze

    def self.grant(user)
      new(user).grant
    end

    def initialize(user)
      @user = user
    end

    def grant
      return false unless regular_account?

      role = GlobalRole.find_by(name: ROLE_NAME)
      return false if role.nil?
      return false if Member.exists?(project_id: nil, user_id: @user.id)

      Member.create!(user: @user, project: nil, roles: [role])
      true
    rescue StandardError => e
      Rails.logger.error("Could not give #{ROLE_NAME} to new account #{@user.id}: #{e.message}")
      false
    end

    private

    # real people only (not the anonymous, system and deleted-user accounts)
    def regular_account?
      @user.instance_of?(User)
    end
  end
end
