# Sends an upload's bytes, sandboxed (UploadsController::SANDBOX): in place
# when it's a type a browser may show (UploadsController::INLINE), or as a
# download. For a project's own uploads, and for one shared publicly.
module ServesUploads
  extend ActiveSupport::Concern

  private

  def serve_in_place(upload)
    inline = upload.content_type.to_s.match?(UploadsController::INLINE)
    serve_upload(upload, inline ? "inline" : "attachment")
  end

  def serve_upload(upload, disposition)
    response.headers.merge!(UploadsController::SANDBOX)
    send_file ActiveStorage::Blob.service.path_for(upload.blob.key),
      filename: upload.filename.to_s, type: upload.content_type.presence || "application/octet-stream", disposition:
  end
end
