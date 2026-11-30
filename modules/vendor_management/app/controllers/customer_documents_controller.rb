class CustomerDocumentsController < ApplicationController
  include FileDelivery

  before_action :find_project
  before_action :authorize
  before_action :find_document, only: %i[download destroy]

  menu_item :vendor_management_customer_documents

  def index
    @can_manage = can_manage?
    @documents = VendorManagement::CustomerDocument.without_data.where(project: @project).includes(:uploaded_by).order(created_at: :desc).to_a
    @counts = @documents.group_by(&:kind).transform_values(&:size)
  end

  def create
    files = Array(params[:files]).select { |f| f.respond_to?(:original_filename) }
    if files.empty?
      redirect_to back_path, alert: t("vendor_management.customer_documents.no_files")
      return
    end

    saved = 0
    errors = []
    files.each do |file|
      document = VendorManagement::CustomerDocument.from_upload(file, project: @project, kind: params[:kind].to_s,
                                                                      reference: params[:reference], user: User.current)
      if document.save
        saved += 1
      else
        errors << "#{file.original_filename}: #{document.errors.full_messages.to_sentence}"
      end
    end

    flash[:notice] = t("vendor_management.customer_documents.uploaded", count: saved) if saved.positive?
    flash[:error] = errors.join(" | ") if errors.any?
    redirect_to back_path
  end

  def download
    send_stored_file(@document.data, @document.filename, @document.content_type)
  end

  def destroy
    @document.destroy
    flash[:notice] = t("vendor_management.customer_documents.deleted")
    redirect_to back_path
  end

  private

  def find_project
    @project = Project.find(params[:project_id])
  end

  def find_document
    @document = VendorManagement::CustomerDocument.where(project: @project).find(params[:id])
  end

  def can_manage?
    User.current.allowed_in_project?(:manage_customer_documents, @project)
  end
  helper_method :can_manage?

  def back_path
    projects_vendor_management_customer_documents_path(@project)
  end
end
