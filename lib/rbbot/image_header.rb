# Plain Ruby, with nothing from overbee or its gems: read_file's script,
# which runs on a host, carries this file's source (see ReadFile::SCRIPT),
# and read_attachment uses it in overbee.
module Rbbot
  # An image's type and size, from its first bytes: PNG, JPEG, GIF or WebP,
  # the images a model can be shown
  module ImageHeader
    module_function

    # The image's media type, from the start of the file, or nil
    def type(head)
      if head.start_with?("\x89PNG\r\n\x1A\n".b) then "image/png"
      elsif head.start_with?("\xFF\xD8\xFF".b) then "image/jpeg"
      elsif head.start_with?("GIF87a", "GIF89a") then "image/gif"
      elsif head.start_with?("RIFF") && head.byteslice(8, 4) == "WEBP" then "image/webp"
      end
    end

    # [width, height] from the image's header, or nil if it isn't there
    def size(type, data)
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
  end
end
