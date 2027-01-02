# Sends an upload's bytes: in place when it's a type a browser may show
# (UploadsController::INLINE), raw, as its View Raw button asks, or as a
# download. For a project's own uploads, and for one shared publicly.
#
# They're sandboxed (UploadsController::SANDBOX), but for an HTML page shown
# in place or raw. Its scripts run with nothing held back, so that a game,
# say, can be shared as a file. That's in overbee's own origin: a page I
# open while signed in can do there what I can, so what's uploaded is
# trusted as overbee's own pages are.
module ServesUploads
  extend ActiveSupport::Concern

  private

  def serve_in_place(upload)
    inline = upload.content_type.to_s.match?(UploadsController::INLINE)
    serve_upload(upload, inline ? "inline" : "attachment")
  end

  # Text as plain text, whatever its type, which the browser then shows.
  # What it can't show, it downloads.
  def serve_raw(upload)
    serve_upload(upload, "inline", type: AttachmentView.new(upload).raw_type)
  end

  def serve_upload(upload, disposition, type: upload.content_type.presence || "application/octet-stream")
    headers = UploadsController::SANDBOX
    headers = headers.except("Content-Security-Policy") if disposition == "inline" && AttachmentView.new(upload).html?
    response.headers.merge!(headers)
    send_file ActiveStorage::Blob.service.path_for(upload.blob.key), filename: upload.filename.to_s, type:, disposition:
  end
end
