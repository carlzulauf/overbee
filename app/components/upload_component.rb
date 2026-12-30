# A file kept with a project: a thumbnail if it's an image the browser can
# show, a play button for a video, which plays it in a dialog over the page,
# else its extension; its name, size, age and the chat it came from, if any;
# and its View, Share, Download and Delete buttons (AttachmentActionsComponent).
# Compact, in a Files widget a column wide, it's its name, size and age,
# opened by its name, and Delete.
class UploadComponent < ApplicationComponent
  def initialize(upload:, project:, compact: false)
    @upload, @project, @compact = upload, project, compact
  end

  # How the model refers to it (see Attachments)
  def reference = @reference ||= Attachments.reference(@upload)

  def path = host_project_upload_path(@project.host, @project, @upload)

  # Its page, which View and its name open
  def page_path = host_project_attachment_path(@project.host, @project, @upload)

  def download_path = download_host_project_upload_path(@project.host, @project, @upload)

  # Its Share popover's form, loaded as the popover first opens
  def share_path = host_project_attachment_share_path(@project.host, @project, @upload)

  # The chat it was attached in, linked to the message, if that's still there
  def origin_link
    chat, message = Attachments.origin(@upload, @project)
    return unless chat
    at = dom_id(message) if message
    safe_join([" · from ", link_to(chat.title_or_default, host_project_chat_path(@project.host, @project, chat, at:, anchor: at),
      class: "link link-hover", data: {turbo_frame: "_top"})])
  end
end
