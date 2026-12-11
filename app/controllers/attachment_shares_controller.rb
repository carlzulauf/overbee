# Shares a project's upload publicly, or stops, and sets the slug of its
# link, from its Share popover (AttachmentShareComponent), on its page or
# in the Files widget, whose popover loads its form from show. The form's
# sent back in its place, with any error, and the popover stays open.
class AttachmentSharesController < ApplicationController
  before_action :find_upload

  # The form, in the frame the Files widget's popover loads it into
  def show
    @share = AttachmentShare.for(@upload)
    @url_prefix = url_prefix
  end

  def update
    @share = AttachmentShare.for(@upload)
    @share.assign_attributes(share_params)
    saved = @share.save
    log_activity("share", host: @host.name, project: @project.key, attachment: @upload.id, public: @share.public?, slug: @share.slug) if saved
    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace(AttachmentShareComponent.form_id(@upload), AttachmentShareComponent.new(share: @share, url_prefix:)),
          status: saved ? :ok : :unprocessable_content
      end
      format.html { redirect_to host_project_attachment_path(@host, @project, @upload), status: :see_other }
    end
  end

  private

  def share_params
    params.expect(share: [:public, :slug])
  end

  def url_prefix = AttachmentShareComponent.url_prefix(request)

  def find_upload
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = @host.projects.find_by(key: params[:key]) or return head(:not_found)
    @upload = @project.uploads.find_by(id: params[:attachment_id]) or head(:not_found)
  end
end
