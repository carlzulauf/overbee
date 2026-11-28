module Markdown
  # Scripts in the model's reply, run in a sandboxed frame rather than the
  # chat's page. They come from:
  #
  # - a fenced block marked to run, ```html embed, whose HTML is the frame's
  #   page (a canvas and the script that draws it, say)
  # - the model's own <script> tags, each a frame of its own
  #
  # The frame is <iframe sandbox="allow-scripts" srcdoc=...>, without
  # allow-same-origin, so its script runs in an opaque origin: it can't
  # read overbee's cookies or DOM, or act as me.
  #
  # One that loads nothing from an untrusted host (Markdown::Trust) runs by
  # itself, under a Content-Security-Policy that lets it fetch only from
  # trusted hosts, whatever its script does. One that loads from another
  # host waits for a click (Media.ask), and then runs with no such limits.
  # Each says how tall it is (application.js sizes the frame).
  module Embed
    ATTRIBUTE = "data-embed"
    SANDBOX = "allow-scripts allow-popups allow-popups-to-escape-sandbox"
    # Where an embed's page loads from, as attributes say
    URL_ATTRIBUTES = %w[src href data poster action]
    # The script in a tweet's embed code, which Markdown::Media plays itself
    TWEET_WIDGETS = %r{\A(?:https?:)?//platform\.twitter\.com/widgets\.js\z}
    # What's never a fetch from elsewhere
    LOCAL = /\A(?:data:|blob:|#|javascript:|about:)/i
    # Reports the page's height to the chat, which sizes the frame to it.
    # The page scrolls only when it's taller than its frame by more than a
    # pixel, as when the chat caps its height: rounding at a fractional
    # zoom can leave the frame a pixel short, which would show a scrollbar.
    RESIZE = <<~JS.squish
      (() => { const root = document.documentElement;
      const fit = () => { root.style.overflowY = root.scrollHeight > innerHeight + 1 ? "auto" : "hidden" };
      new ResizeObserver(() => { fit(); parent.postMessage({ overbeeEmbedHeight:
      Math.ceil(Math.max(root.getBoundingClientRect().height, root.scrollHeight)) }, "*") }).observe(root);
      addEventListener("resize", fit) })()
    JS

    module_function

    # Before sanitizing: each embed's HTML taken out, and a placeholder
    # <span data-embed="N"> left in its place, which a paragraph can hold.
    # Returns the HTML, by N. A tweet's widgets.js just goes.
    def extract(fragment)
      fragment.css("[#{ATTRIBUTE}]").each { it.remove_attribute(ATTRIBUTE) }
      sources = []
      fragment.css("script[src]").each { it.remove if it["src"].strip.match?(TWEET_WIDGETS) }
      fragment.css("pre[lang=html][data-meta=embed], script").each do |node|
        source = (node.name == "pre") ? node.text : script(node)
        placeholder = node.document.create_element("span", ATTRIBUTE => sources.size.to_s)
        sources << source
        node.replace(placeholder)
      end
      sources
    end

    # A script tag as HTML. One on a line of its own is CommonMark's raw HTML,
    # kept as written; one inside a paragraph had its text escaped as
    # Markdown's (&quot; for "), which is undone.
    def script(node)
      return node.to_html if node.ancestors("p").empty?
      node.content = CGI.unescapeHTML(node.content)
      node.to_html
    end

    # After sanitizing: the placeholders as frames, each with an id from
    # prefix, and those loading from untrusted hosts waiting for a click
    def show(fragment, sources, prefix, trust)
      fragment.css("span[#{ATTRIBUTE}]").each_with_index do |placeholder, index|
        source = sources[placeholder.remove_attribute(ATTRIBUTE).value.to_i]
        next placeholder.remove if source.blank?
        id = "#{prefix}_embed_#{index}" if prefix
        urls = urls(source)
        untrusted = urls.reject { trust.trusted?(it) }
        frame = frame(placeholder.document, source, untrusted.empty? ? policy(urls, trust) : nil)
        placeholder.replace(frame)
        if untrusted.empty?
          frame["id"] = id if id
        else
          shown = Media::Shown.new(frame, frame, "embed", untrusted)
          Media.ask(shown, untrusted.first, id, label: label(untrusted.first))
        end
      end
    end

    # The URLs an embed's page loads, as its attributes say: http(s) ones,
    # and relative ones, which would be overbee's, as they are
    def urls(source)
      page = Nokogiri::HTML5(source)
      page.css(URL_ATTRIBUTES.map { "[#{it}]" }.join(", ")).flat_map do |element|
        URL_ATTRIBUTES.filter_map { element[it]&.strip.presence }
      end.reject { it.match?(LOCAL) }.map { it.start_with?("//") ? "https:#{it}" : it }.uniq
    end

    def label(url)
      host = Media.web_uri(url)&.host
      host ? "Run embed (loads from #{host})" : "Run embed (loads #{url.truncate(40)})"
    end

    # The frame, its page the source, with policy (or none) and the script
    # that reports its height ahead of it
    def frame(document, source, policy)
      head = +%(<meta charset="utf-8"><meta name="referrer" content="no-referrer">)
      head << %(<meta http-equiv="Content-Security-Policy" content="#{ERB::Util.html_escape(policy)}">) if policy
      head << %(<style>html,body{margin:0}body{padding:0.5rem;font-family:system-ui,sans-serif}</style>)
      head << %(<script>#{RESIZE}</script>)
      document.create_element("iframe",
        "srcdoc" => "<!doctype html><html><head>#{head}</head><body>#{source}</body></html>",
        "title" => "Embed", "class" => "media media-embed", "sandbox" => SANDBOX,
        "allow" => "fullscreen", "referrerpolicy" => "no-referrer")
    end

    # What a trusted embed may fetch: from the trusted domains (and their
    # subdomains), .local hosts, and the trusted hosts its page names, as
    # Trust can't be put as a pattern for hosts without a dot
    def policy(urls, trust)
      hosts = trust.domains.flat_map { [it, "*.#{it}"] } + ["*.local"] + urls.filter_map { Media.web_uri(it)&.host&.downcase }
      sources = hosts.uniq.flat_map { ["https://#{it}", "http://#{it}"] }.join(" ")
      local = "data: blob:"
      [
        "default-src 'none'",
        "script-src 'unsafe-inline' 'unsafe-eval' #{local} #{sources}",
        "style-src 'unsafe-inline' #{local} #{sources}",
        "img-src #{local} #{sources}",
        "media-src #{local} #{sources}",
        "font-src #{local} #{sources}",
        "connect-src #{local} #{sources}",
        "worker-src #{local} #{sources}",
        "frame-src #{local} #{sources}"
      ].join("; ")
    end
  end
end
