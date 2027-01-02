# How an upload is shown on its page (AttachmentViewComponent), by its
# type, and, for what isn't a type the browser shows itself, by what's in
# it, as a type guessed from a name can't be relied on: config.fish and a
# file with no extension are application/octet-stream.
#
#   view = AttachmentView.new(upload)
#   view.kind   # => :code
#   view.text   # => "dotbox:\n  abbr: dotb\n"
#
# kind is :image, :video, :audio, :html or :pdf, which the browser shows
# from the file; :markdown or :code, from its text; or why it isn't shown:
# :too_big, :binary or :unsupported.
class AttachmentView
  # Text is shown if it's smaller than this
  TEXT_LIMIT = 1.megabyte
  # As much as tells text from a binary file
  HEAD = 8.kilobytes
  HTML = %w[text/html application/xhtml+xml]
  PDF = "application/pdf"
  MARKDOWN = %w[.md .markdown]
  # What its text is served as, whatever its own type, so that the
  # browser shows it rather than downloading it
  PLAIN = "text/plain; charset=utf-8"

  attr_reader :upload

  def initialize(upload)
    @upload = upload
  end

  def name = upload.filename.to_s

  def content_type = upload.content_type.to_s

  def size = upload.byte_size

  def html? = HTML.include?(content_type)

  def kind = @kind ||= browser_kind || text_kind

  # Its text, whole, or nil if it isn't UTF-8 text
  def text
    return @text if defined?(@text)
    text = File.read(path, mode: "r:BOM|UTF-8")
    @text = (text if text.valid_encoding? && !text.include?("\0"))
  end

  # Whether it looks like text, from its start, and isn't something the
  # browser shows itself. Cheap enough to ask of each link in a message.
  def text? = browser_kind.nil? && !head.include?("\0") && utf8?(head)

  # Whether its page shows its text
  def readable? = text? && size < TEXT_LIMIT

  # What the browser's told it is, when it's viewed raw
  def raw_type = text? ? PLAIN : content_type.presence || "application/octet-stream"

  private

  def browser_kind
    return :html if html?
    return :pdf if content_type == PDF
    shown = Attachments.kind(content_type)
    shown if shown.in?(%i[image video audio])
  end

  def text_kind
    return why_not_text unless text?
    return :too_big if size >= TEXT_LIMIT
    return why_not_text unless text
    MARKDOWN.include?(File.extname(name).downcase) ? :markdown : :code
  end

  # An image the browser can't show, or text in another encoding, isn't
  # usefully called binary
  def why_not_text
    return :unsupported if content_type.start_with?("image/", "text/")
    :binary
  end

  def head = @head ||= File.binread(path, HEAD).to_s

  # Its last character may be cut short, by up to three bytes
  def utf8?(bytes)
    cut = (bytes.bytesize < size) ? 3 : 0
    (0..cut).any? { bytes.byteslice(0, bytes.bytesize - it).force_encoding(Encoding::UTF_8).valid_encoding? }
  end

  def path = Attachments.file(upload)
end
