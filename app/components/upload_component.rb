# A file kept with a project: a thumbnail if it's an image the browser can
# show, else its extension; its name, size, age and the chat it came from,
# if any; and View, Download and Delete. Compact, in a Files widget a column
# wide, it's its name, size and age, opened by its name, and Delete.
class UploadComponent < ApplicationComponent
  def initialize(upload:, project:, compact: false)
    @upload, @project, @compact = upload, project, compact
  end

  def thumbnail? = @upload.image? && @upload.content_type.to_s.match?(UploadsController::INLINE)

  def extension = @upload.filename.extension.presence&.first(4) || "file"

  # How the model refers to it (see Attachments)
  def reference = @reference ||= Attachments.reference(@upload)

  def path = host_project_upload_path(@project.host, @project, @upload)

  def download_path = download_host_project_upload_path(@project.host, @project, @upload)

  # The chat it was attached in, linked to the message, if that's still there
  def origin_link
    chat, message = Attachments.origin(@upload, @project)
    return unless chat
    safe_join([" · from ", link_to(chat.title_or_default, host_project_chat_path(@project.host, @project, chat, anchor: (dom_id(message) if message)),
      class: "link link-hover", data: {turbo_frame: "_top"})])
  end
end
