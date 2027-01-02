# A project's attachments as a publicly shared one's Markdown refers to
# them (Markdown::Attached): only those shared too, at their public
# addresses. Any other attachment:ID is PRIVATE, whether it's there or
# not, so the page gives away neither its name nor that it exists.
class SharedAttachments < Attachments
  PRIVATE = "[PRIVATE]"

  # The request is for the public URL, when Settings has none (AttachmentShare.base_url)
  def initialize(project, request)
    super(project)
    @request = request
    @shares = {}
  end

  def find(id)
    upload = super
    upload if upload && share(upload)
  end

  def placeholder = PRIVATE

  def path(upload) = share(upload).file_url(@request)

  def page_path(upload) = share(upload).url(@request)

  def open_path(upload) = page_path(upload)

  def opens?(_upload) = true

  private

  def share(upload)
    return @shares[upload.id] if @shares.key?(upload.id)
    @shares[upload.id] = AttachmentShare.shared.find_by(attachment: upload)
  end
end
