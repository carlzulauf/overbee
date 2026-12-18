module Markdown
  # URLs in the chat as links: a bare URL, which GitHub's autolinks make one
  # in the model's Markdown, and #linkify in my messages, reads as itself
  # without its scheme, shortened in the middle when it's long, keeping the
  # host and the end. A link to plain http, which anyone on the way can
  # read or change, is followed by an "insecure" badge.
  #
  #   Links.label("https://example.com/a/b")  # => "example.com/a/b"
  module Links
    MAX = 80
    # Kept at the end of a shortened one
    TAIL = 20
    ELLIPSIS = "..."
    # A URL in plain text, but for the punctuation that ends a sentence
    # around it, which #trim takes off
    URL = %r{\bhttps?://[^\s<>"]+}i
    TRAILING = /[.,;:!?'"*_~]+\z/
    BADGE_CLASS = "insecure-badge"
    BADGE_TITLE = "Not encrypted: this link uses plain HTTP"

    module_function

    # url without its scheme, at most MAX long, but for a host too long to
    # leave room: its host, ..., and its last TAIL characters
    def label(url)
      text = url.to_s.sub(%r{\Ahttps?://}i, "")
      return text if text.length <= MAX
      host = text[%r{\A[^/?#]*}]
      head = [host.length, MAX - ELLIPSIS.length - TAIL].max
      return text if head + TAIL >= text.length
      "#{text[0, head]}#{ELLIPSIS}#{text[-TAIL..]}"
    end

    def insecure?(url) = url.to_s.match?(%r{\Ahttp://}i)

    # Sanitized HTML's links: those that read as their URL labelled, and
    # those to http badged. An image's link is the image, so it's left be.
    def show(fragment)
      fragment.css("a[href]").each do |link|
        next if link.at_css("img, video, audio, iframe")
        href = link["href"]
        next unless href.match?(%r{\Ahttps?://}i)
        if bare?(link.text, href)
          link.content = label(href)
          link["title"] ||= href
        end
        link.add_next_sibling(badge(link.document)) if insecure?(href)
      end
    end

    # GitHub's autolinks: the URL as it is, or www. with http:// added
    def bare?(text, href)
      text == href || "http://#{text}" == href
    end

    def badge(document)
      document.create_element("span", "insecure", "class" => BADGE_CLASS, "title" => BADGE_TITLE)
    end

    # Plain text, escaped, with its URLs as links, labelled and badged
    def linkify(text)
      text = text.to_s
      parts = []
      at = 0
      while (match = URL.match(text, at))
        url = trim(match[0])
        parts << ERB::Util.html_escape(text[at...match.begin(0)])
        parts << link_html(url)
        at = match.begin(0) + url.length
      end
      parts << ERB::Util.html_escape(text[at..])
      ActiveSupport::SafeBuffer.new.safe_concat(parts.join)
    end

    # Without what ends the sentence it's in: punctuation, and a closing
    # bracket it didn't open
    def trim(url)
      loop do
        trimmed = url.sub(TRAILING, "")
        trimmed = trimmed.chop if unbalanced_close?(trimmed)
        return trimmed if trimmed == url
        url = trimmed
      end
    end

    def unbalanced_close?(url)
      {")" => "(", "]" => "[", "}" => "{"}.any? do |close, open|
        url.end_with?(close) && url.count(close) > url.count(open)
      end
    end

    def link_html(url)
      return ERB::Util.html_escape(url) if url.match?(%r{\Ahttps?://\z}i)
      link = %(<a href="#{ERB::Util.html_escape(url)}" title="#{ERB::Util.html_escape(url)}" target="_blank" rel="noopener noreferrer">#{ERB::Util.html_escape(label(url))}</a>)
      return link unless insecure?(url)
      %(#{link}<span class="#{BADGE_CLASS}" title="#{BADGE_TITLE}">insecure</span>)
    end
  end
end
