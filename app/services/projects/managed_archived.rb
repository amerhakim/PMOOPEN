module Projects
  # Archived projects drop out of the project list for everybody but administrators. A project manager (or program
  # manager) keeps seeing the archived projects of his or her own there, and can bring them back (unarchive), like an
  # administrator; nobody else gets either.
  class ManagedArchived
    ROLE_NAMES = ["Project Manager", "Program Manager"].freeze

    # => the archived projects the user manages
    def self.scope(user)
      return Project.none unless user&.logged?

      Project.where(active: false,
                    id: Member.joins(:roles).where(user_id: user.id, roles: { name: ROLE_NAMES }).select(:project_id))
    end

    def self.manages?(user, project)
      project.present? && scope(user).exists?(id: project.id)
    end
  end
end
