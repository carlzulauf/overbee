module Api
  # A file the CLI attaches (/attach), uploaded to the project's attachments
  # as one dropped on its page is: the chat's project, or, before there's a
  # chat, the project of the directory the session's in, which this saves.
  # It answers with the attachment and the line the CLI puts in my message.
  class AttachmentsController < BaseController
    before_action :find_chat, if: -> { params[:chat_slug].present? }

    def create
      file = params.require(:file)
      raise Error.new("Send the file as multipart form data, as file.", :bad_request) unless file.respond_to?(:original_filename)
      project = @chat ? @chat.project : find_project
      project.touch_access!
      blob = ActiveStorage::Blob.create_and_upload!(io: file, filename: file.original_filename, content_type: file.content_type)
      project.uploads.attach(blob)
      upload = project.uploads.find_by!(blob_id: blob.id)
      log_activity("upload", host: project.host.name, project: project.key, files: 1)
      render json: {attachment: {id: upload.id, filename: upload.filename.to_s, content_type: upload.content_type,
                                 byte_size: upload.byte_size, line: Attachments.attached_line(upload)}}, status: :created
    end
  end
end
