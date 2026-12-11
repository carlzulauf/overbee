# A project's upload on a page of its own, which the Files widget's View
# opens: the project's header (ProjectHeaderComponent), its name leading
# back to the project, and the file in an embedded player, as an image, or
# as a link to open or download it (see Attachments.kind), with its Share
# popover (AttachmentShareComponent). The bytes are UploadsController's to
# serve.
class AttachmentsController < ApplicationController
  before_action :find_upload

  def show
    @kind = Attachments.kind(@upload.content_type)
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
