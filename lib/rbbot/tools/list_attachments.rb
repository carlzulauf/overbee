module Rbbot
  module Tools
    # The chat's project's attachments (see Attachments), a page at a time,
    # each with the Markdown that shows it in a reply
    class ListAttachments < Tool
      PER_PAGE = 20
      LIMIT = 100

      parameters properties: {
        query: {type: "string", description: "Part of the filename to look for, ignoring case"},
        type: {type: "string", description: "The start of the content type, such as image, video or text/csv"},
        offset: {type: "integer", description: "How many to skip, for the next page"},
        limit: {type: "integer", description: "How many to list, at most #{LIMIT}"}
      }

      def description(context = nil)
        <<~TEXT.squish
          Lists the project's attachments: files overbee keeps for the project, which the
          user drops on its page, and which #{tool(:upload_attachment, context)} adds. Newest first,
          #{PER_PAGE} at a time. Each line has the attachment's id, name, type, size, when it was
          added and where from, and the Markdown that shows it in your reply, to copy as it
          is: ![name](attachment:ID) shows an image, video or audio inline, and
          [name](attachment:ID) links to any file. #{tool(:read_attachment, context)} reads one.
        TEXT
      end

      def available?(context) = context.chat&.project.present?

      def call(arguments, context)
        offset = arguments["offset"].to_i.clamp(0..)
        limit = (arguments["limit"] || PER_PAGE).to_i.clamp(1, LIMIT)
        attachments = Attachments.new(context.chat.project)
        uploads = attachments.list(query: arguments["query"], type: arguments["type"]).offset(offset).limit(limit + 1).to_a
        return "No attachments#{" match" if arguments["query"].present? || arguments["type"].present?}#{" from offset #{offset}" if offset > 0}." if uploads.empty?
        lines = table(uploads.first(limit).map { |upload| row(upload, context.chat) })
        lines << "More: offset #{offset + limit}" if uploads.size > limit
        lines.join("\n")
      end

      private

      def row(upload, chat)
        [upload.id.to_s, upload.filename.to_s, upload.content_type.to_s, upload.byte_size.to_fs(:human_size),
          upload.created_at.in_time_zone.strftime("%Y-%m-%d %H:%M"), origin(upload, chat), Attachments.markdown(upload)]
      end

      def origin(upload, chat)
        chat_id = Attachments.chat_id(upload) or return "from the user"
        (chat_id == chat.id) ? "from this chat" : "from chat #{chat_id}"
      end

      # Columns padded to line up, but for the last
      def table(rows)
        widths = rows.transpose.map { |column| column.map(&:length).max }
        rows.map do |row|
          row.each_with_index.map { |cell, index| (index == row.size - 1) ? cell : cell.ljust(widths[index]) }.join("  ")
        end
      end
    end
  end
end
