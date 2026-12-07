module Rbbot
  module Tools
    # One of the chat's project's attachments (see Attachments), read in
    # overbee, where it's kept: text as read_file numbers it, an image for
    # the model to look at, as read_file gives one, or, with save_to, a
    # copy on the chat's host, for its scripts to work on (see
    # Context#copy_to_host), once I've approved it.
    class ReadAttachment < Tool
      # Types that are text, beyond text/*
      TEXT = %r{\Aapplication/(json|ld\+json|xml|yaml|x-yaml|toml|javascript|x-javascript|sql|x-sh|x-ruby|x-python|graphql|x-ndjson|.*\+(json|xml))\z}
      # Types that might be anything, and are read as text if they look it
      UNKNOWN = ["", "application/octet-stream"]

      def parameters(context = nil)
        {"type" => "object", "properties" => {
          "id" => {"type" => "integer", "description" => "The attachment's id, as #{tool(:list_attachments, context)} gives it"},
          "offset" => {"type" => "integer", "description" => "The number of the first line to read, for text"},
          "limit" => {"type" => "integer", "description" => "How many lines to read, at most #{ReadFile::LIMIT}"},
          "save_to" => {"type" => "string", "description" => "A path on the host, relative to the project's directory, to copy the file to, rather than reading it"}
        }, "required" => ["id"]}
      end

      def description(context = nil)
        images = if context&.images?
          "an image (PNG, JPEG, GIF or WebP, up to #{ReadFile::IMAGE_LIMIT / 1_000_000} MB) comes back as the image itself, for you to look at"
        else
          "it can't show you images"
        end
        <<~TEXT.squish
          Reads one of the project's attachments, by its id (see #{tool(:list_attachments, context)}). Text
          comes back as its lines, each numbered, as #{tool(:read_file, context)} gives them: #{ReadFile::LIMIT} at most,
          from offset, or limit lines. #{images.upcase_first}. For any other file, such as
          a zip, a PDF or a database dump, give save_to, a path on the host, to copy it
          there, and then work on it with a script. Copying it needs the user's approval.
        TEXT
      end

      def available?(context) = context.chat&.project.present?

      def call(arguments, context)
        upload = Attachments.new(context.chat.project).find(arguments["id"])
        return "Error: there's no attachment #{arguments["id"]} in this project. #{tool(:list_attachments, context)} lists them." unless upload
        return save(upload, arguments["save_to"], context) if arguments["save_to"].present?
        file = Attachments.file(upload)
        head = File.open(file, "rb") { it.read(8192) }.to_s
        return image(upload, context) if ImageHeader.type(head)
        return text(file, arguments) if text?(upload.content_type, head)
        "#{about(upload)} isn't text, so it can't be read here. Give save_to, a path on the host, " \
          "to copy it there and work on it with a script."
      rescue SystemCallError => e
        "Error: attachment #{upload.id}'s file can't be read (#{e.message})."
      end

      private

      def about(upload) = Attachments.about(upload)

      def text?(content_type, head)
        type = content_type.to_s.split(";").first.to_s.strip.downcase
        return false if head.include?("\0")
        type.start_with?("text/") || type.match?(TEXT) || UNKNOWN.include?(type)
      end

      def text(file, arguments)
        first = [arguments["offset"].to_i, 1].max
        limit = (arguments["limit"] || ReadFile::LIMIT).to_i.clamp(1, ReadFile::LIMIT)
        Rbbot.truncate(NumberedLines.format(File.foreach(file), first, limit), Rbbot::OUTPUT_LIMIT * 2)
      end

      def image(upload, context)
        unless context.images?
          return "#{about(upload)} is an image, which this chat's model can't be shown. " \
            "It shows in a reply as #{Attachments.markdown(upload)}."
        end
        image = Attachments.image(upload)
        return image if image.is_a?(Image)
        "Error: #{image} Save a copy onto the host with save_to, to work on it there."
      end

      def save(upload, path, context)
        if upload.byte_size > Attachments::LIMIT
          return "Error: #{about(upload)} is over the #{Attachments::LIMIT.to_fs(:human_size)} that can be copied onto a host."
        end
        summary = "Copy attachment #{upload.id}, #{about(upload)}, to #{path} on #{context.host.name}"
        script = File.open(Attachments.file(upload), "rb") do |file|
          context.copy_to_host(path, from: file, size: upload.byte_size, tool: name, summary:)
        end
        return Context.failure(script) unless script.success?
        "Saved #{upload.filename} (#{upload.byte_size.to_fs(:human_size)}) to #{script.stdout.lines.last.to_s.strip.presence || path}."
      end
    end
  end
end
