# An upload's square at the start of its row (UploadComponent), size
# wide: an image's thumbnail, a play button for a video, which plays it in
# a dialog centered over the page (video_dialog_controller.js), closed by
# its ✕ or a click outside it, or else its extension.
class UploadThumbnailComponent < ApplicationComponent
  def initialize(upload:, project:, size:)
    @upload, @project, @size = upload, project, size
  end

  def thumbnail? = @upload.image? && @upload.content_type.to_s.match?(UploadsController::INLINE)

  def video? = Attachments.kind(@upload.content_type) == :video

  def extension = @upload.filename.extension.presence&.first(4) || "file"

  def path = host_project_upload_path(@project.host, @project, @upload)

  def dialog_id = "upload_#{@upload.id}_player"
end
