module Rbbot
  module Tools
    # A file's lines, numbered, read by Ruby on the chat's host. An image
    # (PNG, JPEG, GIF or WebP) comes back as an Rbbot::Image, for the model
    # to look at, in a chat whose model can be shown one (Context#images?).
    # It comes from the host as a line about it, then its base64, which is
    # left out of the script's record.
    class ReadFile < Tool
      LIMIT = 2000
      # The most an image can be, in bytes. Its base64, a third more, stays
      # inside what Runner keeps of a stream, and under the 5 MB an image
      # can be on Bedrock (the Claude API takes 10 MB).
      IMAGE_LIMIT = 3_000_000
      # The longest side, in pixels, an image a model's shown can have
      IMAGE_SIDE = 8000
      # How the host's output starts for an image
      IMAGE = "IMAGE "

      # Run on the host as a HostCall, with ImageHeader and NumberedLines,
      # which are plain Ruby, ahead of it
      SCRIPT = [
        Pathname(__dir__).join("../image_header.rb").read,
        Pathname(__dir__).join("../numbered_lines.rb").read,
        <<~'BODY'
          args = RBBOT_DATA
          shown = args.fetch("path")
          path = File.expand_path(shown)
          first = [args.fetch("offset").to_i, 1].max
          limit = args.fetch("limit")

          def megabytes(bytes) = format("%.1f MB", bytes / 1_000_000.0)

          begin
            head = File.open(path, "rb") { |file| file.read(8192) }.to_s
            if (type = Rbbot::ImageHeader.type(head))
              abort "#{shown} is an image, which this chat's model can't be shown" unless args["images"]
              size = File.size(path)
              if size > args.fetch("image_limit")
                abort "#{shown} is a #{megabytes(size)} image, over the #{megabytes(args.fetch("image_limit"))} that can be shown. " \
                  "Make a smaller copy of it (scaled down, or as a JPEG), and read that."
              end
              data = File.binread(path)
              width, height = Rbbot::ImageHeader.size(type, data)
              abort "#{shown} doesn't look like a whole #{type.delete_prefix("image/").upcase} image" unless width
              if [width, height].max > args.fetch("image_side")
                abort "#{shown} is #{width}×#{height}, and an image a model's shown can be #{args.fetch("image_side")} pixels a side at most. " \
                  "Make a smaller copy of it, and read that."
              end
              rbbot_output("IMAGE #{type} #{size} #{width} #{height}\n#{[data].pack("m0")}")
              exit
            end
            # A NUL early on means a binary file, which as lines would only be
            # noise to the model
            abort "#{shown} is a binary file, not text, so it can't be shown" if head.include?("\0")
            rbbot_output(Rbbot::NumberedLines.format(File.foreach(path), first, limit))
          rescue SystemCallError => e
            abort e.message
          end
        BODY
      ].join("\n")

      parameters properties: {
        path: {type: "string", description: "The file's path, relative to the project's directory or absolute"},
        offset: {type: "integer", description: "The number of the first line to read"},
        limit: {type: "integer", description: "How many lines to read, at most #{LIMIT}"}
      }, required: %w[path]
      concurrent!

      def description(context = nil)
        images = if context&.images?
          "An image (PNG, JPEG, GIF or WebP, up to #{IMAGE_LIMIT / 1_000_000} MB) comes back as the image itself, for you to look at. " \
            "Other binary files can't be read."
        else
          "It can't read binary files, such as images."
        end
        <<~TEXT.squish
          Reads a text file on the host, relative to the project's directory, and returns
          its lines, each numbered. #{images} Reads #{LIMIT} lines at most, from offset (the
          first line's number, 1 by default), or limit lines.
        TEXT
      end

      def call(arguments, context)
        limit = arguments["limit"].to_i.clamp(1, LIMIT) if arguments["limit"]
        data = {path: arguments["path"], offset: arguments["offset"] || 1, limit: limit || LIMIT,
                images: context.images?, image_limit: IMAGE_LIMIT, image_side: IMAGE_SIDE}
        reading = HostCall.new(SCRIPT, data)
        script = context.run_ruby(reading.source, tool: name, lint: false, approve: false,
          record_stdout: ->(stdout) { record(reading.output(stdout) || stdout) })
        return "Error: #{script.stderr.presence&.strip || script.status}" unless script.success?
        if reading.output(script.full_stdout).nil? && script.note.present?
          return "Error: #{arguments["path"]} came back cut short, so it can't be shown"
        end
        output = reading.output!(script.full_stdout)
        return image(arguments["path"], output) if image?(output)
        Rbbot.truncate(output, Rbbot::OUTPUT_LIMIT * 2)
      rescue HostCall::Error => e
        "Error: #{e.message}"
      end

      private

      def image?(output) = output.start_with?(IMAGE)

      # What's kept of the output in the script's record: an image's line
      # about it, without its base64
      def record(output) = image?(output) ? "#{output.lines.first.chomp} [its base64 isn't kept]" : output

      def image(path, output)
        header, data = output.split("\n", 2)
        _, media_type, bytes, width, height = header.split
        Image.new(path:, media_type:, bytes: bytes.to_i, width: width.to_i, height: height.to_i, data: data.to_s)
      end
    end
  end
end
