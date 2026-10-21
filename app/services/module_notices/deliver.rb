module ModuleNotices
  # Puts one in-app notification in the bell of each recipient (once per person and event). Only the bell:
  # no e-mail is sent (the notification is created as already mailed).
  class Deliver
    def self.call(**args)
      new(**args).call
    end

    def initialize(kind:, subject:, project:, title:, url:, recipients:, due_on: nil)
      @kind = kind
      @subject = subject
      @project = project
      @title = title
      @url = url
      @recipients = recipients
      @due_on = due_on
    end

    # => the number of notifications created
    def call
      return 0 if @recipients.empty?

      notice = ModuleNotice.find_or_create_by!(kind: @kind, subject_type: @subject.class.name, subject_id: @subject.id) do |n|
        n.assign_attributes(project: @project, title: @title.to_s.truncate(250), url: @url, due_on: @due_on)
      end
      @recipients.count { |user| deliver_to(user, notice) }
    end

    private

    def deliver_to(user, notice)
      return false if Notification.exists?(resource: notice, recipient: user)

      result = Notifications::CreateService
               .new(user: User.system)
               .call(recipient_id: user.id, resource: notice, reason: :subscribed, read_ian: false)
      return false unless result.success?

      # the bell only: mark it as already mailed so that no e-mail is ever attempted for it
      result.result.update_columns(mail_alert_sent: true, mail_reminder_sent: true)
      true
    end
  end
end
