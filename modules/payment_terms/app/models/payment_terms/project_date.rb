module PaymentTerms
  # The start and the end of a project. Each is a date picked by hand, or taken from a milestone of the project: then the
  # date is the milestone's and follows it, and the hand-picked one is not kept.
  class ProjectDate < ApplicationRecord
    self.table_name = "project_dates"

    belongs_to :project
    belongs_to :start_milestone, class_name: "WorkPackage", optional: true
    belongs_to :end_milestone, class_name: "WorkPackage", optional: true

    before_validation :drop_hand_picked_date_of_milestones
    validate :milestones_belong_to_the_project
    validate :end_not_before_start

    # The milestones a project can take its start or end from: the ones that have a date.
    def self.milestones_of(project)
      project.work_packages.joins(:type).where(types: { is_milestone: true }).where.not(due_date: nil).order(:due_date, :id)
    end

    def start_on = start_milestone ? date_of(start_milestone) : start_date
    def end_on = end_milestone ? date_of(end_milestone) : end_date

    private

    def date_of(milestone) = milestone.due_date || milestone.start_date

    def drop_hand_picked_date_of_milestones
      self.start_date = nil if start_milestone_id.present?
      self.end_date = nil if end_milestone_id.present?
    end

    def milestones_belong_to_the_project
      { start_milestone: start_milestone, end_milestone: end_milestone }.each do |attribute, milestone|
        next if milestone.nil? || (milestone.project_id == project_id && milestone.type&.is_milestone)

        errors.add(attribute, :invalid)
      end
    end

    def end_not_before_start
      return if start_on.blank? || end_on.blank? || end_on >= start_on

      errors.add(:end_date, :greater_than_or_equal_to, count: start_on)
    end
  end
end
