class ProjectDatesController < ApplicationController
  before_action :find_project
  before_action :authorize

  menu_item :project_dates

  def show
    load_page
  end

  def update
    @dates = PaymentTerms::ProjectDate.find_or_initialize_by(project: @project)
    @dates.assign_attributes(dates_params)

    from_overview = params[:return_to] == "overview"

    if @dates.save
      flash[:notice] = t("project_dates.saved")
      redirect_to(from_overview ? project_path(@project) : projects_project_dates_path(@project))
    elsif from_overview
      flash[:error] = @dates.errors.full_messages.to_sentence
      redirect_to project_path(@project)
    else
      load_page(@dates)
      render :show, status: :unprocessable_entity
    end
  end

  private

  def find_project
    @project = Project.find(params[:project_id])
  end

  def load_page(dates = nil)
    @dates = dates || PaymentTerms::ProjectDate.find_or_initialize_by(project: @project)
    @milestones = PaymentTerms::ProjectDate.milestones_of(@project)
    @can_edit = User.current.allowed_in_project?(:edit_project_dates, @project)
  end

  # Each end comes in one of two modes: a date picked by hand, or a milestone (then no date is taken from the form).
  def dates_params
    p = params.fetch(:project_date, {})
    %w[start end].each_with_object({}) do |side, attrs|
      if p["#{side}_mode"] == "milestone"
        attrs["#{side}_milestone_id"] = p["#{side}_milestone_id"].presence
        attrs["#{side}_date"] = nil
      else
        attrs["#{side}_milestone_id"] = nil
        attrs["#{side}_date"] = p["#{side}_date"].presence
      end
    end
  end
end
