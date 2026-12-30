# One thing the global search found, or lists as recent (see
# GlobalSearch): an attachment, with a thumbnail or its extension, opening
# the file, or a chat, opening it at the matching message, with a snippet
# of it. Each says which project, on which machine, it's in, and when.
class SearchResultComponent < ApplicationComponent
  with_collection_parameter :result

  def initialize(result:)
    @result = result
    @project = result.project
    @host = @project.host
  end

  def attachment? = @result.kind == :attachment

  def upload = @result.upload

  def chat = @result.chat

  def thumbnail? = upload.image? && upload.content_type.to_s.match?(UploadsController::INLINE)

  def extension = upload.filename.extension.presence&.first(4) || "file"

  def title = attachment? ? upload.filename.to_s : chat.title_or_default

  def path
    if attachment? then host_project_upload_path(@host, @project, upload)
    else host_project_chat_path(@host, @project, chat, at: @result.anchor, anchor: @result.anchor)
    end
  end

  # A file opens in a tab of its own, as the project's page opens it
  def link_options
    attachment? ? {target: "_blank", rel: "noopener", data: {turbo: false}} : {data: {turbo_frame: "_top"}}
  end

  def project_link
    link_to "#{@project.name}@#{@host.name}", host_project_path(@host, @project),
      class: "link link-hover", data: {turbo_frame: "_top"}, title: @project.display_directory
  end

  def time_tag
    tag.time("#{time_ago_in_words(@result.at)} ago", datetime: @result.at.iso8601, title: l(@result.at, format: :long))
  end
end
