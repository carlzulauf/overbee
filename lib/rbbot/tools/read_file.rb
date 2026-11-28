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

      SCRIPT = <<~'RUBY'
        require "json"

        args = JSON.parse(DATA.read)
        shown = args.fetch("path")
        path = File.expand_path(shown)
        first = [args.fetch("offset").to_i, 1].max
        limit = args.fetch("limit")

        def image_type(head)
          if head.start_with?("\x89PNG\r\n\x1A\n".b) then "image/png"
          elsif head.start_with?("\xFF\xD8\xFF".b) then "image/jpeg"
          elsif head.start_with?("GIF87a", "GIF89a") then "image/gif"
          elsif head.start_with?("RIFF") && head.byteslice(8, 4) == "WEBP" then "image/webp"
          end
        end

        # [width, height] from the image's header, or nil if it isn't there
        def image_size(type, data)
          case type
          when "image/png" then data.byteslice(16, 8)&.unpack("NN")
          when "image/gif" then data.byteslice(6, 4)&.unpack("vv")
          when "image/webp" then webp_size(data)
          when "image/jpeg" then jpeg_size(data)
          end&.then { |size| size if size.size == 2 && size.all?(Integer) }
        end

        def webp_size(data)
          case data.byteslice(12, 4)
          when "VP8 " then data.byteslice(26, 4)&.unpack("vv")&.map { |side| side & 0x3FFF }
          when "VP8L"
            bits = data.byteslice(21, 4)&.unpack1("V") or return
            [(bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1]
          when "VP8X"
            sides = data.byteslice(24, 6) or return
            [sides.byteslice(0, 3), sides.byteslice(3, 3)].map { |side| (side + "\0".b).unpack1("V") + 1 } if sides.bytesize == 6
          end
        end

        # The first start-of-frame segment's, past whatever metadata (EXIF,
        # say, with its own thumbnail) comes before it
        def jpeg_size(data)
          pos = 2
          while pos + 9 <= data.bytesize
            return unless data.getbyte(pos) == 0xFF
            marker = data.getbyte(pos + 1)
            if marker == 0xFF
              pos += 1
              next
            end
            if (0xC0..0xCF).cover?(marker) && ![0xC4, 0xC8, 0xCC].include?(marker)
              height, width = data.byteslice(pos + 5, 4).unpack("nn")
              return [width, height]
            end
            pos += 2 + data.byteslice(pos + 2, 2).unpack1("n")
          end
        end

        def megabytes(bytes) = format("%.1f MB", bytes / 1_000_000.0)

        begin
          head = File.open(path, "rb") { |file| file.read(8192) }.to_s
          if (type = image_type(head))
            abort "#{shown} is an image, which this chat's model can't be shown" unless args["images"]
            size = File.size(path)
            if size > args.fetch("image_limit")
              abort "#{shown} is a #{megabytes(size)} image, over the #{megabytes(args.fetch("image_limit"))} read_file can show. " \
                "Make a smaller copy of it (scaled down, or as a JPEG), and read that."
            end
            data = File.binread(path)
            width, height = image_size(type, data)
            abort "#{shown} doesn't look like a whole #{type.delete_prefix("image/").upcase} image" unless width
            if [width, height].max > args.fetch("image_side")
              abort "#{shown} is #{width}×#{height}, and an image a model's shown can be #{args.fetch("image_side")} pixels a side at most. " \
                "Make a smaller copy of it, and read that."
            end
            puts "IMAGE #{type} #{size} #{width} #{height}"
            print [data].pack("m0")
            exit
          end
          # A NUL early on means a binary file, which as lines would only be
          # noise to the model
          abort "#{shown} is a binary file, not text, so read_file can't show it" if head.include?("\0")
          lines = File.foreach(path).with_index(1).lazy.drop(first - 1).first(limit + 1)
        rescue SystemCallError => e
          abort e.message
        end

        lines.first(limit).each do |line, number|
          line = line.chomp.scrub
          line = "#{line[0, 2000]} [… #{line.length - 2000} characters cut]" if line.length > 2000
          puts format("%6d\t%s", number, line)
        end
        puts "[… more lines follow; read on from offset #{lines.last[1]}]" if lines.size > limit
        puts "[the file has no lines there]" if lines.empty?
      RUBY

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
        script = context.run_ruby(Rbbot.with_data(SCRIPT, data), tool: name, lint: false, approve: false,
          record_stdout: ->(stdout) { image?(stdout) ? "#{stdout.lines.first.chomp} [its base64 isn't kept]" : stdout })
        return "Error: #{script.stderr.presence&.strip || script.status}" unless script.success?
        return image(arguments["path"], script) if image?(script.full_stdout)
        Rbbot.truncate(script.stdout, Rbbot::OUTPUT_LIMIT * 2)
      end

      private

      def image?(stdout) = stdout.start_with?(IMAGE)

      def image(path, script)
        return "Error: #{path} came back cut short, so it can't be shown" if script.note.present?
        header, data = script.full_stdout.split("\n", 2)
        _, media_type, bytes, width, height = header.split
        Image.new(path:, media_type:, bytes: bytes.to_i, width: width.to_i, height: height.to_i, data: data.to_s)
      end
    end
  end
end
