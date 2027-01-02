# A project's upload on a page of its own, which the Files widget's View
# opens: the project's header (ProjectHeaderComponent), its name leading
# back to the project, and the file as AttachmentViewComponent shows it,
# with its Share popover (AttachmentShareComponent). With raw=true, it's the
# file by itself. The bytes the page shows are UploadsController's to serve.
class AttachmentsController < ApplicationController
  include ServesUploads

  before_action :find_upload

  def show
    return serve_raw(@upload) if params[:raw] == "true"
    @view = AttachmentView.new(@upload)
    @share = AttachmentShare.for(@upload)
    @app_header = {logo: :project, logo_label: @project.name, logo_href: host_project_path(@host, @project)}
  end

  private

  def find_upload
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = @host.projects.find_by(key: params[:key]) or return head(:not_found)
    @upload = @project.uploads.includes(:blob).find_by(id: params[:id]) or head(:not_found)
  end
end
