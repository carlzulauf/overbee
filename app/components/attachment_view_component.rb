# An upload, as its page shows it, its project's or the one shared
# publicly: what the browser shows by itself, from its file_path, and text
# as the Show file widget has it, Markdown rendered and the rest
# highlighted by Rouge. Otherwise it says why it isn't shown
# (AttachmentView#kind).
#
# An HTML page's frame isn't sandboxed, nor is the page (ServesUploads), so
# that what's shared, such as a game, works as it would anywhere.
#
# attachments resolves Markdown's attachment:ID references: Attachments, or
# SharedAttachments on a public page.
class AttachmentViewComponent < ApplicationComponent
  attr_reader :view, :file_path

  delegate :kind, :name, to: :view

  def initialize(view:, file_path:, attachments:)
    @view, @file_path, @attachments = view, file_path, attachments
  end

  def markdown = Markdown.to_html(view.text, id: "attachment_#{view.upload.id}", attachments: @attachments)

  def code = Markdown.highlight_file(view.text, name)

  def why_not
    type = view.content_type.presence || "unknown type"
    case kind
    when :too_big
      "This file is too big to show here: it's #{number_to_human_size(view.size)}, and text has to be under #{number_to_human_size(AttachmentView::TEXT_LIMIT)}."
    when :binary then "This is a binary file (#{type}), which can't be shown here."
    when :unsupported then "This file's format (#{type}) isn't supported here."
    end
  end
end
