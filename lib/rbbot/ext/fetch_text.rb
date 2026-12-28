# rbbot-doc: `fetch_text(url)` gets a web page as readable Markdown, with its
#   title, headings, text, lists, links, tables and code, and without its
#   scripts, styles, menus and footers: use it to read a page rather than
#   scraping its HTML. It returns 20,000 characters at most (`max:` for
#   more), and plain text or JSON as it is. `html_text(html, url)` does the
#   same for HTML you have.

# Reading a web page as Markdown, with Ruby's standard library alone, so it
# works with any host's Ruby. It's a reader's view, not a browser: it
# doesn't run JavaScript, so a page that's drawn by it comes back with
# little or nothing.
module FetchText
  class Error < StandardError; end

  MAX = 20_000
  BIGGEST = 10_000_000
  REDIRECTS = 5
  AGENT = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36 rbbot"
  ACCEPT = "text/html,application/xhtml+xml,text/plain;q=0.9,application/json;q=0.9,*/*;q=0.5"

  # Whole elements that aren't the page's text
  DROPPED = %w[script style noscript template svg canvas iframe object select button dialog head]
  # Around the text, outside a page's main or article
  CHROME = %w[nav header footer aside]
  BLOCKS = %w[p div section article main header footer aside blockquote figure figcaption details summary address
    table thead tbody tfoot dl dd center fieldset]
  ENTITIES = {
    "amp" => "&", "lt" => "<", "gt" => ">", "quot" => '"', "apos" => "'", "nbsp" => " ", "ndash" => "–",
    "mdash" => "—", "hellip" => "…", "lsquo" => "‘", "rsquo" => "’", "ldquo" => "“", "rdquo" => "”",
    "laquo" => "«", "raquo" => "»", "copy" => "©", "reg" => "®", "trade" => "™", "middot" => "·",
    "bull" => "•", "times" => "×", "deg" => "°", "rarr" => "→", "larr" => "←", "shy" => ""
  }

  module_function

  # The page at url, as Markdown, after its title and where it ended up
  def fetch(url, max: MAX)
    body, type, final = get(url.to_s)
    text =
      if type.match?(%r{html|xml\+xhtml}) || (type.empty? && body.lstrip.start_with?("<"))
        markdown(body, base: final)
      elsif type.match?(%r{\Atext/|json|xml|javascript|yaml|toml})
        body
      elsif type.include?("pdf")
        raise Error, "#{final} is a PDF: save it (File.binwrite(path, Faraday.get(url).body)) and read it with pdftotext"
      else
        raise Error, "#{final} is #{type}, not text"
      end
    cut(text, max)
  end

  # HTML as Markdown: its title, then the page's main text
  def markdown(html, base: nil)
    require "uri"
    html = utf8(html.to_s)
    title = html[%r{<title[^>]*>(.*?)</title>}im, 1]
    title = decode(title.gsub(/<[^>]*>/, "")).gsub(/\s+/, " ").strip if title
    text = Converter.new(main(html), base).to_s
    [("# #{title}" if title && !title.empty?), ("URL: #{base}" if base), text].compact.join("\n\n")
  end

  # The page's main or article when it has one, otherwise its body without
  # what's around the text
  def main(html)
    html = html.gsub(/<!--.*?-->/m, "").gsub(/<!\[CDATA\[.*?\]\]>/m, "")
    DROPPED.each { |tag| html = html.gsub(%r{<#{tag}\b[^>]*>.*?</#{tag}\s*>}im, " ") }
    chosen = html[%r{<main\b[^>]*>.*</main\s*>}im] || html[%r{<article\b[^>]*>.*</article\s*>}im] ||
      html[%r{<[^>]+role\s*=\s*["']?main\b[^>]*>.*}im]
    return chosen.gsub(%r{<nav\b[^>]*>.*?</nav\s*>}im, " ") if chosen
    body = html[%r{<body\b[^>]*>(.*)}im, 1] || html
    CHROME.each { |tag| body = body.gsub(%r{<#{tag}\b[^>]*>.*?</#{tag}\s*>}im, " ") }
    body
  end

  def decode(text)
    text.gsub(/&(#x[0-9a-f]+|#\d+|[a-z][a-z0-9]*);/i) do
      name = $1
      if name.start_with?("#x", "#X") then character(name[2..].to_i(16))
      elsif name.start_with?("#") then character(name[1..].to_i)
      else ENTITIES.fetch(name.downcase) { "&#{name};" }
      end
    end
  end

  # A character by its code point, or nothing for one that isn't
  def character(code)
    code.chr(Encoding::UTF_8)
  rescue RangeError
    ""
  end

  def cut(text, max)
    return text if text.length <= max
    "#{text[0, max]}\n\n[Cut at #{max} of #{text.length} characters: pass a larger max: for more.]"
  end

  def utf8(text)
    text = text.dup.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
    text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "")
  end

  # The body, its content type and the URL it came from, after redirects
  def get(url, redirects: REDIRECTS)
    require "net/http"
    require "openssl"
    uri = URI(url)
    raise Error, "#{url} isn't an http(s) URL" unless uri.is_a?(URI::HTTP) && uri.host
    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 10, read_timeout: 20) do |http|
      request = Net::HTTP::Get.new(uri, "User-Agent" => AGENT, "Accept" => ACCEPT, "Accept-Language" => "en")
      http.request(request) do |response|
        case response
        when Net::HTTPRedirection
          raise Error, "#{url} redirected too many times" if redirects.zero?
          return get(URI.join(url, response["location"]).to_s, redirects: redirects - 1)
        when Net::HTTPSuccess
          return [read(response, url), response["content-type"].to_s.downcase, url]
        else
          raise Error, "#{url} answered #{response.code} #{response.message}".strip
        end
      end
    end
  rescue SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError => e
    raise Error, "couldn't fetch #{url} (#{e.class}: #{e.message})"
  end

  def read(response, url)
    body = +""
    response.read_body do |chunk|
      body << chunk
      raise Error, "#{url} is over #{BIGGEST / 1_000_000} MB" if body.bytesize > BIGGEST
    end
    charset = response.type_params["charset"] || body[0, 2048][/<meta[^>]+charset=["']?([\w-]+)/i, 1]
    body.force_encoding(encoding(charset))
    utf8(body)
  end

  def encoding(charset)
    charset ? Encoding.find(charset) : Encoding::UTF_8
  rescue ArgumentError
    Encoding::UTF_8
  end

  # Walks HTML's tags and text, writing Markdown
  class Converter
    HEADINGS = %w[h1 h2 h3 h4 h5 h6]

    def initialize(html, base)
      @html, @base = html, base
      @out = +""
      @lists = []
      @links = []
      @pre = 0
    end

    def to_s
      @html.scan(%r{<(/?)([a-zA-Z][a-zA-Z0-9]*)((?:[^>"']|"[^"]*"|'[^']*')*)>|([^<]+|<)}m) do |closing, tag, attributes, text|
        if text then text(text)
        elsif closing.empty? then open_tag(tag.downcase, attributes)
        else close_tag(tag.downcase)
        end
      end
      @out.gsub(/[ \t]+\n/, "\n").gsub(/\n{3,}/, "\n\n").strip
    end

    private

    def text(text)
      text = FetchText.decode(text)
      return @out << text if @pre.positive?
      text = text.gsub(/\s+/, " ")
      text = text.lstrip if @out.empty? || @out.end_with?("\n", " ", "(", "[")
      @out << text
    end

    def open_tag(tag, attributes)
      case tag
      when *HEADINGS then block("#{"#" * tag[1].to_i} ")
      when "br" then @out << "\n"
      when "hr" then block("---") && block
      when "ul", "ol" then start_list(tag)
      when "li" then item
      when "pre" then block("```\n") && @pre += 1
      when "code" then @out << "`" if @pre.zero?
      when "a" then link(attributes)
      when "tr" then start_row
      when "th", "td" then cell(tag)
      when "dt" then block
      when *BLOCKS then block
      end
    end

    def close_tag(tag)
      case tag
      when *HEADINGS then block
      when "ul", "ol" then end_list
      when "pre" then end_pre
      when "code" then @out << "`" if @pre.zero?
      when "a" then end_link
      when "th", "td" then @out << " |"
      when "tr" then end_row
      when *BLOCKS then block
      end
    end

    def end_pre
      return if @pre.zero?
      @pre -= 1
      @out.sub!(/\n*\z/, "\n```")
      block
    end

    def start_row
      @out << "\n|"
      @cells = 0
      @header = false
    end

    def cell(tag)
      @cells = @cells.to_i + 1
      @header = true if tag == "th"
      @out << " "
    end

    # A row of headings is followed by the line that makes it a table's head
    def end_row
      @out << "\n|#{" --- |" * @cells}" if @header && @cells.to_i.positive?
      @header = false
    end

    # A paragraph break, but none just after a list item's marker, as a
    # paragraph in an item starts on its line
    def block(start = nil)
      return true if start.nil? && @out.match?(/(?:\A|\n) *(?:-|\d+\.) \z/)
      @out.sub!(/[ \t]*\n*\z/, "")
      @out << "\n\n" unless @out.empty?
      @out << start if start
      true
    end

    def start_list(tag)
      @lists << {kind: tag, number: 0}
      @out << "\n" unless @lists.size > 1
    end

    def end_list
      @lists.pop
      block if @lists.empty?
    end

    def item
      list = @lists.last || {kind: "ul", number: 0}
      list[:number] += 1
      if list[:number] == 1 && @lists.size == 1
        block
      else
        @out.sub!(/\s*\z/, "")
        @out << "\n" unless @out.empty?
      end
      @out << ("  " * [@lists.size - 1, 0].max) << ((list[:kind] == "ol") ? "#{list[:number]}. " : "- ")
    end

    def link(attributes)
      match = attributes.match(/\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i)
      href = match && (match[1] || match[2] || match[3])
      @links << {at: @out.length, href: href && FetchText.decode(href.strip)}
    end

    def end_link
      link = @links.pop or return
      label = @out[link[:at]..].to_s
      url = absolute(link[:href])
      return if url.nil? || label.strip.empty?
      @out[link[:at]..] = "[#{label.strip}](#{url})#{" " if label.end_with?(" ")}"
    end

    def absolute(href)
      return if href.nil? || href.empty? || href.start_with?("#", "javascript:", "mailto:", "tel:", "data:")
      @base ? URI.join(@base, href).to_s : href
    rescue URI::Error
      href
    end
  end
end

def fetch_text(url, max: FetchText::MAX) = FetchText.fetch(url, max:)

def html_text(html, url = nil) = FetchText.markdown(html, base: url)
