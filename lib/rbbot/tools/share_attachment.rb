module Rbbot
  module Tools
    # One of the project's attachments shared publicly (AttachmentShare), or
    # no longer, so a model can show a screenshot or recording outside
    # overbee, as in a GitHub pull request. Sharing asks for approval (a
    # :share, with a sentence saying what's shared where), as it makes the
    # file anyone's to see; stopping doesn't. Links start with the public
    # URL set in Settings (Setting.public_url): with none, there's no link
    # the model could give that would work elsewhere, so it isn't shared.
    class ShareAttachment < Tool
      parameters properties: {
        id: {type: "integer", description: "The attachment's id"},
        public: {type: "boolean", description: "true to share it, the default, or false to stop sharing it"}
      }, required: %w[id]

      def description(context = nil)
        <<~TEXT.squish
          Shares one of the project's attachments publicly, by its id, or stops sharing it, so
          anyone with its link can see it without signing in: use it to show a screenshot or
          recording in a GitHub pull request or issue, rather than pushing it to a branch.
          Upload a file first with #{tool(:upload_attachment, context)}. It returns the
          attachment's page and the direct URL of its file, with the Markdown to use: GitHub
          shows images (PNG, JPEG, GIF, WebP) inline, but only links to a video, so make a short
          recording a GIF to show it inline. Sharing needs the user's approval. Stop sharing what
          shouldn't stay public.
        TEXT
      end

      def available?(context) = context.chat&.project.present?

      def call(arguments, context)
        upload = Attachments.new(context.chat.project).find(arguments["id"]) or
          return "Error: there's no attachment #{arguments["id"]} in this project. #{tool(:list_attachments, context)} lists them."
        share = AttachmentShare.for(upload)
        (arguments["public"] == false) ? unshare(share, upload) : share(share, upload, context)
      end

      private

      def share(share, upload, context)
        return already_shared(share, upload) if share.persisted? && share.public?
        unless Setting.public_url
          return "Error: there's no public URL for overbee, so a link wouldn't work outside it. " \
            "Ask the user to set one in Settings, under Sharing."
        end
        decision = context.request_approval(:share, summary: "Share #{Attachments.about(upload)} publicly, at #{share.url}")
        return "Error: sharing was declined#{": #{decision.reason}" if decision.reason}." unless decision.approved?
        share.update!(public: true)
        "Shared #{Attachments.about(upload)} publicly. #{links(share, upload)}"
      end

      def already_shared(share, upload) = "#{Attachments.about(upload)} is already shared publicly. #{links(share, upload)}"

      def unshare(share, upload)
        return "#{Attachments.about(upload)} isn't shared." unless share.persisted? && share.public?
        share.update!(public: false)
        "#{Attachments.about(upload)} is no longer shared: its links are gone."
      end

      # Its page, its file, and the Markdown for a pull request: an image
      # inline, anything else a link to its page, which plays a video
      def links(share, upload)
        name = upload.filename.to_s.gsub(/([\\\[\]])/) { "\\#{it}" }
        markdown = (Attachments.kind(upload.content_type) == :image) ? "![#{name}](#{share.file_url})" : "[#{name}](#{share.url})"
        "Its page: #{share.url}\nIts file: #{share.file_url}\nMarkdown for GitHub: #{markdown}"
      end
    end
  end
end
