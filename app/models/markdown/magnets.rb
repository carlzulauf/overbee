module Markdown
  # Magnet links, to torrents, as links: [magnet](magnet:?xt=...), and a
  # magnet URI written as code. They're copied as any link is, from the
  # browser's menu for it.
  #
  # The sanitizer would drop magnet: as an unknown scheme, so #mark keeps a
  # link's href, before sanitizing, as a data-magnet attribute, which #show
  # puts back after. A magnet URI opens the torrent app the browser hands
  # it to, rather than a page, so it isn't opened in a tab.
  module Magnets
    ATTRIBUTE = "data-magnet"
    URI = /\Amagnet:\?\S+\z/i
    # A code one's shown shortened, kept whole in the title
    MAX = 80

    module_function

    def magnet?(text) = text.to_s.strip.match?(URI)

    # Before sanitizing
    def mark(fragment)
      fragment.css("a[href]").each do |link|
        next unless magnet?(link["href"])
        link[ATTRIBUTE] = link["href"].strip
        link.remove_attribute("href")
      end
    end

    # After sanitizing: marked links, and code that's just a magnet URI,
    # outside a link, as links
    def show(fragment)
      fragment.css("a[#{ATTRIBUTE}]").each do |link|
        uri = link.delete(ATTRIBUTE).value
        link["href"] = uri
        link["title"] ||= uri
      end
      fragment.css("code").each do |code|
        next unless code.ancestors("a, pre").empty? && magnet?(code.text)
        uri = code.text.strip
        link = code.document.create_element("a", "href" => uri, "title" => uri)
        code.replace(link)
        link.add_child(code)
        code.content = uri.truncate(MAX)
      end
    end
  end
end
