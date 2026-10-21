module ModuleNotices
  # Who is told about something in a project: the people holding one of the named roles in it, who are allowed
  # to see it and have not switched that notification off in their Notification settings. A person with no
  # saved settings row yet counts as "on" (the default). permission: nil skips the permission check (an archived project has none).
  class Recipients
    def self.for(project, setting:, roles:, permission:)
      user_ids = Member.joins(:roles).where(project_id: project.id, roles: { name: roles }).distinct.pluck(:user_id)
      switched_off = NotificationSetting.where(setting => false, user_id: user_ids).pluck(:user_id)
      users = User.active.where(id: user_ids - switched_off)
      permission ? users.select { |user| user.allowed_in_project?(permission, project) } : users.to_a
    end
  end
end
