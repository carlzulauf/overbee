module Markdown
  # The project's own files in a reply, referred to as attachment:ID (see
  # Attachments): ![chart](attachment:42) shows chart.png, and
  # [the log](attachment:43) links to access.log.
  #
  # The sanitizer would drop attachment: as an unknown scheme, so #mark
  # rewrites those srcs and hrefs, before sanitizing, as a data-attachment
  # attribute, which #show and #links resolve after, against the chat's
  # project. They're served by overbee itself (UploadsController), so
  # they're trusted, and shown inline only as UploadsController::INLINE
  # would serve them: an image (SVG too) or video or audio plays, HTML and
  # PDF are a link that opens them in a tab, text one that opens its page,
  # and anything else is a link to download it.
  module Attached
    ATTRIBUTE = "data-attachment"

    module_function

    # Before sanitizing: an attachment:ID image (or the model's <video> or
    # <audio>) as an <img data-attachment>, and a link's href as the
    # attribute
    def mark(fragment)
      fragment.css("img[src], video[src], audio[src]").each do |element|
        id = Attachments.id(element["src"]) or next
        alt = element["alt"].presence || element["title"].to_s
        element.replace(element.document.create_element("img", ATTRIBUTE => id.to_s, "alt" => alt))
      end
      fragment.css("a[href]").each do |link|
        id = Attachments.id(link["href"]) or next
        link.remove_attribute("href")
        link[ATTRIBUTE] = id.to_s
      end
    end

    # An <img data-attachment> as the file shows: Media::Shown for an image
    # or a player, which keeps its media id, and nil for a link or text
    def show(img, attachments)
      id = img[ATTRIBUTE].to_i
      upload = attachments&.find(id)
      unless upload
        missing = attachments&.placeholder || "attachment #{id} (not found)"
        return text(img, attachments ? missing : reference(img["alt"], id))
      end
      path = attachments.path(upload)
      alt = img["alt"].presence || upload.filename.to_s
      case Attachments.kind(upload.content_type)
      when :image then image(img, path, alt)
      when :video, :audio then player(img, path, alt, Attachments.kind(upload.content_type))
      else
        img.ancestors("a").empty? ? img.replace(file(img.document, upload, attachments, alt)) : text(img, alt)
        nil
      end
    end

    # After #show: links to attachments, to its page for text, or to the
    # file, which the browser opens or downloads by its type; or their text
    # when it isn't found, or the placeholder in place of it all
    def links(fragment, attachments)
      fragment.css("a[#{ATTRIBUTE}]").each do |link|
        id = link.remove_attribute(ATTRIBUTE).value.to_i
        upload = attachments&.find(id)
        next link["href"] = attachments.open_path(upload) if upload
        next text(link, attachments.placeholder) if attachments&.placeholder
        note = attachments ? " (attachment #{id} not found)" : " (#{Attachments::SCHEME}#{id})"
        link.add_next_sibling(link.document.create_text_node(note))
        link.replace(link.children)
      end
    end

    def image(img, path, alt)
      shown = img.document.create_element("img", "src" => path, "alt" => alt, "loading" => "lazy")
      img.replace(shown)
      linked = shown.ancestors("a").empty?
      shown.wrap(shown.document.create_element("a", "href" => path)) if linked
      Media::Shown.new(shown, linked ? shown.parent : shown, "image", [path])
    end

    def player(img, path, alt, kind)
      shown = img.document.create_element(kind.to_s, "src" => path, "title" => alt,
        "controls" => "", "preload" => "metadata", "class" => "media")
      img.replace(shown)
      Media::Shown.new(shown, shown, kind.to_s, [path])
    end

    # A link to a file that isn't shown in the page: HTML, PDF and text open
    # in a tab, the rest download, with its type and size
    def file(document, upload, attachments, label)
      opens = attachments.opens?(upload)
      span = document.create_element("span", "class" => "attachment-file")
      span << document.create_element("a", label,
        "href" => opens ? attachments.open_path(upload) : attachments.download_path(upload),
        "class" => opens ? "attachment-open" : "attachment-download")
      span << document.create_text_node(" ")
      span << document.create_element("small", "(#{type_name(upload)}, #{upload.byte_size.to_fs(:human_size)})")
      span
    end

    def type_name(upload)
      upload.filename.extension.presence&.upcase || upload.content_type.to_s.split("/").last.to_s.delete_prefix("x-").upcase.presence || "file"
    end

    def reference(alt, id) = [alt.presence, "#{Attachments::SCHEME}#{id}"].compact.join(" ")

    def text(node, content)
      node.replace(node.document.create_text_node(content))
      nil
    end
  end
end
