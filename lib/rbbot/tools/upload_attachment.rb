module Rbbot
  module Tools
    # A file on the chat's host, copied into the project's attachments (see
    # Attachments) once I've approved it: streamed into a temporary file
    # here (Context#copy_from_host), its type found from its bytes by
    # Marcel, as Active Storage does, and its blob marked as the model's,
    # with the chat and the tool call, so the project page can say where it
    # came from.
    class UploadAttachment < Tool
      def description(context = nil)
        <<~TEXT.squish
          Uploads a file from the host to the project's attachments, such as a screenshot
          you took or a chart you drew, so the user can see it in the chat and keep it.
          It returns the new attachment's id and the Markdown that shows it in your reply,
          to copy as it is: ![name](attachment:ID). That Markdown works only in overbee: to show
          it elsewhere, as in a GitHub pull request, share it with #{tool(:share_attachment, context)}.
          Uploading needs the user's approval. Files can be #{Attachments::LIMIT.to_fs(:human_size)} at most.
        TEXT
      end

      parameters properties: {
        path: {type: "string", description: "The file's path on the host, relative to the project's directory or absolute"},
        name: {type: "string", description: "The attachment's filename, the file's own by default"}
      }, required: %w[path]

      def available?(context) = context.chat&.project.present?

      def call(arguments, context)
        path = arguments["path"].to_s
        filename = ActiveStorage::Filename.new(arguments["name"].presence || File.basename(path)).sanitized
        return "Error: #{path.inspect} has no filename; give name." if filename.blank? || filename.in?(%w[. ..])
        project = context.chat.project
        summary = "Upload #{path} from #{context.host.name} to #{project.name}'s attachments#{" as #{filename}" if filename != File.basename(path)}"
        Tempfile.create(["rbbot-upload", File.extname(filename)], binmode: true) do |file|
          script = context.copy_from_host(path, to: file, limit: Attachments::LIMIT, tool: name, summary:)
          return Context.failure(script) unless script.success?
          file.flush
          file.rewind
          upload = attach(project, file, filename, context)
          "Uploaded #{path} as attachment #{upload.id}, #{upload.filename} (#{upload.content_type}, " \
            "#{upload.byte_size.to_fs(:human_size)}). Show it in your reply with: #{Attachments.markdown(upload)}"
        end
      end

      private

      def attach(project, file, filename, context)
        content_type = Marcel::MimeType.for(file, name: filename)
        file.rewind
        ProjectUploads.new(project).add_one(io: file, filename:, content_type:, identify: false,
          metadata: {"source" => "rbbot", "chat_id" => context.chat.id, "tool_call_id" => context.tool_call_id})
      end
    end
  end
end
