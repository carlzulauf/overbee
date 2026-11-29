# A project's attachments: the files on its landing page (Project#uploads),
# as rbbot's models and the chat see them. A reply refers to one as
# attachment:ID, the ActiveStorage::Attachment's id, which Markdown::Media
# resolves here, against the chat's own project only, so a model can't show
# another project's files by guessing ids.
#
#   attachments = Attachments.new(project)
#   upload = attachments.find(42)      # nil if it isn't this project's
#   attachments.path(upload)           # => "/hosts/frix/projects/overbee/uploads/42"
#   Attachments.markdown(upload)       # => "![chart.png](attachment:42)"
#
# What's shown inline follows UploadsController::INLINE, what the browser
# is served inline: images (SVG among them, which an <img> never runs
# script in), video and audio. HTML is only ever a link to download.
class Attachments
  # The most a model can upload, or copy onto a host, in bytes
  LIMIT = 100.megabytes
  SCHEME = "attachment:"
  REFERENCE = /\Aattachment:(\d+)\z/
  IMAGE = %r{\Aimage/(png|jpeg|gif|webp|avif|bmp|svg\+xml)\z}

  attr_reader :project

  def initialize(project)
    @project = project
    @found = {}
  end

  # The id in an attachment:ID reference, or nil if it isn't one
  def self.id(reference) = reference.to_s.strip[REFERENCE, 1]&.to_i

  # How a file of content_type is shown: :image, :video or :audio inline,
  # :inline as a link that opens it (PDF, plain text), or :download
  def self.kind(content_type)
    type = content_type.to_s
    if type.match?(IMAGE) then :image
    elsif !type.match?(UploadsController::INLINE) then :download
    elsif type.start_with?("video/") then :video
    elsif type.start_with?("audio/") then :audio
    else :inline
    end
  end

  # The short reference to one, attachment:ID, as a reply or a message uses it
  def self.reference(upload) = "#{SCHEME}#{upload.id}"

  # The Markdown that shows one in a reply, an image or player for what
  # plays inline, and a link otherwise
  def self.markdown(upload)
    name = upload.filename.to_s.gsub(/([\\\[\]])/) { "\\#{it}" }
    link = "[#{name}](#{reference(upload)})"
    kind(upload.content_type).in?(%i[image video audio]) ? "!#{link}" : link
  end

  # The line in my message that says I attached it, which the model reads,
  # and can read_attachment by its id
  def self.attached_line(upload)
    "[Attached: #{upload.filename} (#{upload.content_type}, #{upload.byte_size.to_fs(:human_size)}), #{reference(upload)}]"
  end

  # The project's upload of that id, with its blob, looked up once a render
  def find(id)
    id = id.to_i
    return @found[id] if @found.key?(id)
    @found[id] = project&.uploads&.includes(:blob)&.find_by(id:)
  end

  # The project's attachments, newest first, those whose filename has query
  # in it (ignoring case), and whose content type starts with type
  def list(query: nil, type: nil)
    scope = project.uploads.joins(:blob).includes(:blob).order(created_at: :desc, id: :desc)
    scope = scope.where("active_storage_blobs.filename LIKE ? ESCAPE '\\'", "%#{like(query)}%") if query.present?
    scope = scope.where("active_storage_blobs.content_type LIKE ? ESCAPE '\\'", "#{like(type.downcase)}%") if type.present?
    scope
  end

  # The chat a model uploaded it from, which its blob's metadata says (see
  # Rbbot::Tools::UploadAttachment), or nil if it was mine
  def self.chat_id(upload)
    metadata = upload.blob.metadata.to_h.stringify_keys
    metadata["chat_id"] if metadata["source"] == "rbbot"
  end

  # The project's chat a model uploaded it from, and the message whose tool
  # call did, if they're still there
  def self.origin(upload, project)
    id = chat_id(upload) or return
    chat = project.chats.find_by(id:) or return
    tool_call_id = upload.blob.metadata.to_h.stringify_keys["tool_call_id"]
    [chat, (ToolCall.joins(:message).where(messages: {chat_id: chat.id}).find_by(id: tool_call_id)&.message if tool_call_id)]
  end

  # The bytes, in overbee's own storage, as UploadsController serves them
  def self.file(upload) = ActiveStorage::Blob.service.path_for(upload.blob.key)

  def path(upload) = routes.host_project_upload_path(project.host, project, upload)

  def download_path(upload) = routes.download_host_project_upload_path(project.host, project, upload)

  private

  def routes = Rails.application.routes.url_helpers

  def like(text) = ActiveRecord::Base.sanitize_sql_like(text.to_s)
end
