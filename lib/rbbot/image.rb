module Rbbot
  # An image a tool gives the model to look at, as read_file does with an
  # image file in a chat whose model can be shown one (see Context#images?).
  # data is the image's bytes, base64-encoded. As text, which is what's
  # recorded as the call's result and shown in the chat, it's a line about
  # the image:
  #
  #   image = Rbbot::Image.new(path: "shot.png", media_type: "image/png", bytes: 28_238, width: 1100, height: 700, data: "iVBOR…")
  #   image.to_s    # => "Image: shot.png (PNG, 1100×700, 27.6 KB)"
  #   image.to_mcp  # => {type: "image", data: "iVBOR…", mimeType: "image/png"}
  Image = Data.define(:path, :media_type, :bytes, :width, :height, :data) do
    def to_s = "Image: #{path} (#{format}, #{width}×#{height}, #{bytes.to_fs(:human_size)})"

    # As MCP's tools/call gives an image in a result's content
    def to_mcp = {type: "image", data:, mimeType: media_type}

    def format = (media_type == "image/webp") ? "WebP" : media_type.delete_prefix("image/").upcase

    def inspect = "#<Rbbot::Image #{self}>"
  end
end
