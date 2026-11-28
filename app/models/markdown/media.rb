module Markdown
  # Images and players in the model's Markdown, as the chat shows them.
  # An image, ![alt](url), shows from an http(s) URL, linked to itself, and
  # is a player when the URL is one of:
  #
  # - a video file (.mp4, .webm, .mov, ...) or an audio file (.mp3, .wav, ...)
  # - a YouTube video (watch, youtu.be, shorts, embed or live, with its t=),
  #   played from youtube-nocookie.com
  # - a Vimeo video
  # - a tweet, on twitter.com or x.com, as Twitter's own embed
  #
  # The model's <video> and <audio> play too, and the embed code it may know,
  # an <iframe> of one of those or a tweet's <blockquote class="twitter-tweet">,
  # becomes the same player. Every URL fetched is absolute http(s), so none
  # reaches overbee itself.
  #
  # Media from a host that isn't trusted (Markdown::Trust) waits for a
  # click: a button saying what and from where, with the media in a
  # <template>, which the browser doesn't fetch, until it's loaded
  # (blocked_media_controller.js).
  module Media
    VIDEO = %w[.mp4 .webm .mov .m4v .ogv]
    AUDIO = %w[.mp3 .m4a .aac .oga .ogg .opus .wav .flac]
    # Sandboxed, but for what the players need to run and open their links
    SANDBOX = "allow-scripts allow-same-origin allow-popups allow-popups-to-escape-sandbox allow-presentation"
    ALLOW = "encrypted-media; picture-in-picture; fullscreen"

    # kind is :video, :audio or :tweet, and src the frame that plays it, or
    # nil for a file the browser plays itself
    Player = Data.define(:kind, :src)

    module_function

    # Embed code, before it's sanitized, as an image of the URL it shows,
    # which #show makes a player again. Any other iframe goes. The project's
    # files, attachment:ID, are marked for #show (see Markdown::Attached).
    def unwrap(fragment)
      Attached.mark(fragment)
      fragment.css("iframe").each do |frame|
        player(frame["src"]) ? frame.replace(image(frame, frame["src"], frame["title"])) : frame.remove
      end
      fragment.css("blockquote.twitter-tweet").each do |quote|
        url = quote.css("a[href]").map { it["href"] }.rfind { player(it)&.kind == :tweet }
        quote.replace(image(quote, url, "Tweet")) if url
      end
    end

    # What's shown: the element, the outermost node of it (an image's link),
    # what it is, and the URLs it fetches
    Shown = Data.define(:element, :outer, :kind, :urls)

    # Sanitized HTML's images, video and audio, as the chat shows them, each
    # with an id from prefix and its place in the message, and those from
    # hosts trust doesn't trust waiting for a click. The project's files,
    # from attachments, are overbee's own, so always trusted.
    def show(fragment, prefix, trust, attachments = nil)
      fragment.css("img, video, audio").each_with_index do |element, index|
        attached = element[Attached::ATTRIBUTE]
        shown = if attached then Attached.show(element, attachments)
        elsif element.name == "img" then show_image(element)
        else show_media(element)
        end
        next unless shown
        id = "#{prefix}_media_#{index}" if prefix
        untrusted = attached ? [] : shown.urls.reject { trust.trusted?(it) }
        if untrusted.empty?
          shown.element["id"] = id if id
        else
          ask(shown, untrusted.first, id)
        end
      end
      Attached.links(fragment, attachments)
    end

    # An image as itself, or its player, or its alt text if it isn't on the web
    def show_image(img)
      src = img["src"]
      unless web?(src)
        img.replace(img.document.create_text_node(img["alt"].presence || src.to_s))
        return
      end
      player = player(src)
      shown = if player&.src then frame(img, player)
      elsif player then media(img, player.kind)
      end
      if shown
        img.replace(shown)
        return Shown.new(shown, shown, player.kind.to_s, [src])
      end
      img["loading"] = "lazy"
      img["referrerpolicy"] = "no-referrer"
      linked = img.ancestors("a").empty?
      img.wrap(img.document.create_element("a", "href" => src, "target" => "_blank", "rel" => "noopener noreferrer")) if linked
      Shown.new(img, linked ? img.parent : img, "image", [src])
    end

    # The model's own <video> or <audio>, with controls, and only web URLs
    def show_media(element)
      element.css("source").each { it.remove unless web?(it["src"]) }
      %w[src poster].each { element.remove_attribute(it) if element[it] && !web?(element[it]) }
      element["controls"] = ""
      element["preload"] = "metadata"
      element["class"] = "media"
      urls = [element["src"], element["poster"], *element.css("source").map { it["src"] }].compact
      Shown.new(element, element, element.name, urls)
    end

    # In place of what's shown, a button to load it, from url's host (or
    # saying label), with it in a template till then
    def ask(shown, url, id, label: nil)
      document = shown.outer.document
      holder = document.create_element("span", "class" => "media-blocked",
        "data-controller" => "blocked-media", "data-blocked-media-url-value" => url)
      holder["id"] = id if id
      button = document.create_element("button", "type" => "button", "title" => url, "data-action" => "blocked-media#load")
      button.content = label || "Load #{shown.kind} from #{web_uri(url).host}"
      template = document.create_element("template")
      shown.outer.replace(holder)
      holder << button
      holder << template
      template << shown.outer
    end

    def media(img, kind)
      img.document.create_element(kind.to_s, "src" => img["src"], "controls" => "", "preload" => "metadata", "class" => "media").tap do |element|
        element["title"] = img["alt"] if img["alt"].present?
      end
    end

    # A tweet is dark here, which the page can't know it isn't, as a
    # broadcast renders one message for everyone: tweet_controller.js makes
    # it light on a light page. It never scrolls, as its frame is sized to it.
    def frame(img, player)
      title = img["alt"].presence || img["title"].presence || player.kind.to_s.titleize
      img.document.create_element("iframe",
        "src" => player.src, "title" => title, "class" => "media media-#{player.kind}",
        "loading" => "lazy", "sandbox" => SANDBOX, "allow" => ALLOW, "allowfullscreen" => "",
        "referrerpolicy" => "strict-origin-when-cross-origin").tap do |frame|
        next unless player.kind == :tweet
        frame["scrolling"] = "no"
        frame["data-controller"] = "tweet"
      end
    end

    def image(node, src, alt)
      node.document.create_element("img", "src" => src.to_s, "alt" => alt.to_s)
    end

    # What a URL plays as, or nil for an image
    def player(url)
      uri = web_uri(url) or return
      host = uri.host.downcase.delete_prefix("www.").delete_prefix("m.").delete_prefix("mobile.")
      query = URI.decode_www_form(uri.query.to_s).to_h
      extension = File.extname(uri.path.to_s).downcase
      if (id = youtube_id(host, uri.path, query)) then Player.new(:video, youtube_src(id, query))
      elsif (id = vimeo_id(host, uri.path)) then Player.new(:video, "https://player.vimeo.com/video/#{id}")
      elsif (id = tweet_id(host, uri.path, query)) then Player.new(:tweet, "https://platform.twitter.com/embed/Tweet.html?id=#{id}&dnt=true&theme=dark")
      elsif VIDEO.include?(extension) then Player.new(:video, nil)
      elsif AUDIO.include?(extension) then Player.new(:audio, nil)
      end
    rescue ArgumentError
      nil
    end

    def youtube_id(host, path, query)
      id = case host
      when "youtu.be" then path[%r{\A/([\w-]{11})}, 1]
      when "youtube.com", "music.youtube.com", "youtube-nocookie.com"
        (path == "/watch") ? query["v"] : path[%r{\A/(?:embed|shorts|live|v)/([\w-]{11})}, 1]
      end
      id if id&.match?(/\A[\w-]{11}\z/)
    end

    def youtube_src(id, query)
      start = seconds(query["t"] || query["start"])
      "https://www.youtube-nocookie.com/embed/#{id}#{"?start=#{start}" if start&.positive?}"
    end

    # 90, 90s or 1m30s
    def seconds(time)
      return if time.blank?
      return time.to_i if time.match?(/\A\d+\z/)
      time.scan(/(\d+)([hms])/).sum { |count, unit| count.to_i * {"h" => 3600, "m" => 60, "s" => 1}.fetch(unit) }
    end

    def vimeo_id(host, path)
      case host
      when "vimeo.com" then path[%r{\A/(?:.*/)?(\d+)/?\z}, 1]
      when "player.vimeo.com" then path[%r{\A/video/(\d+)}, 1]
      end
    end

    def tweet_id(host, path, query)
      case host
      when "twitter.com", "x.com" then path[%r{\A/\w+/status(?:es)?/(\d+)}, 1]
      when "platform.twitter.com" then query["id"] if path == "/embed/Tweet.html" && query["id"]&.match?(/\A\d+\z/)
      end
    end

    def web?(url) = web_uri(url).present?

    def web_uri(url)
      uri = URI.parse(url.to_s.strip)
      uri if uri.is_a?(URI::HTTP) && uri.host.present?
    rescue URI::InvalidURIError
      nil
    end
  end
end
