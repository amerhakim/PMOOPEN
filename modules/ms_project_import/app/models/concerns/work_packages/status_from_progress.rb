module WorkPackages
  # The status follows the % complete: 100 % is Completed, any progress is In progress, 0 % is New. It runs whenever a work
  # package's % complete (or, for a summary task, its rolled-up %) changes. Statuses people choose on purpose are left
  # alone: On hold and Rejected never change by themselves, a status picked in the same save wins, and the RAID items
  # (Risk, Issue, Action, Decision) are not progress-based.
  module StatusFromProgress
    extend ActiveSupport::Concern

    KEEP_STATUSES = ["On hold", "Rejected"].freeze
    SKIP_TYPES = %w[Risk Issue Action Decision].freeze

    included do
      before_save :status_follow_progress, if: :status_progress_changed?
    end

    def self.target_name(percent)
      if percent >= 100 then "Completed"
      elsif percent.positive? then "In progress"
      else "New"
      end
    end

    private

    def status_progress_changed?
      will_save_change_to_done_ratio? || will_save_change_to_derived_done_ratio?
    end

    def status_follow_progress
      return unless Setting.work_package_done_ratio == "field" # with status-based progress the status IS the progress
      return if type.nil? || SKIP_TYPES.include?(type.name)
      return if status && KEEP_STATUSES.include?(status.name)
      return if persisted? && will_save_change_to_status_id?

      name = StatusFromProgress.target_name((derived_done_ratio || done_ratio).to_i)
      return if status&.name == name

      target = Status.find_by(name:)
      self.status = target if target
    end
  end
end
