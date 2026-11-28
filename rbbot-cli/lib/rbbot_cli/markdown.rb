require "kramdown"
require "kramdown-parser-gfm"

module RbbotCli
  # A message's Markdown, for a terminal, as kramdown reads GitHub's: each
  # top-level block as its lines, wrapped to the width, so the session can
  # tell the blocks a streaming message has finished from the one still
  # growing. What the web shows as images, players and HTML is written as the
  # model wrote it: an image as its ![alt](url), and HTML as its source. An
  # attachment, ![chart](attachment:42), is written as it is too, linked to
  # its page on overbee once #attachments is the chat's project's uploads URL.
  class Markdown
    SMART_QUOTES = {lsquo: "‘", rsquo: "’", ldquo: "“", rdquo: "”"}
    SYMBOLS = {hellip: "…", mdash: "—", ndash: "–", laquo: "«", raquo: "»", laquo_space: "« ", raquo_space: " »"}

    ATTACHMENT = /\Aattachment:(\d+)\z/

    # The URL attachment:ID links go under, as .../uploads/, or nil
    attr_accessor :attachments

    def initialize(terminal, highlighter, attachments: nil)
      @t = terminal
      @highlighter = highlighter
      @attachments = attachments
    end

    # Where a link or image goes: an attachment's page, or the URL as written
    def target(url)
      id = url.to_s.strip[ATTACHMENT, 1]
      (id && attachments) ? "#{attachments}#{id}" : url.to_s
    end

    # [[line, ...], ...], a list of lines for each block
    def blocks(text, width)
      root = Kramdown::Document.new(text.to_s, input: "GFM", hard_wrap: false, auto_ids: false, smart_quotes: "apos,apos,quot,quot").root
      top = root.children.reject { it.type == :blank }
      top.each_with_index.map do |el, index|
        (el.type == :html_element) ? html_block(source(text.to_s, el, top[index + 1]), width) : block(el, width)
      end.reject(&:empty?)
    rescue
      [Ansi.word_wrap(text.to_s, width)]
    end

    private

    def block(el, width)
      case el.type
      when :p then Ansi.word_wrap(inline(el), width)
      when :header then Ansi.word_wrap(@t.paint(inline(el), *[:bold, (:underline if el.options[:level] == 1)].compact), width)
      when :codeblock then code(el, width)
      when :ul, :ol then list(el, width)
      when :blockquote then children(el, width - 2).map { @t.paint("│ ", :gray) + it }
      when :hr then [@t.paint("─" * [width, 60].min, :gray)]
      when :table then table(el, width)
      when :math then Ansi.word_wrap(el.value, width)
      when :html_element then html_block(html(el), width)
      when :xml_comment, :comment then []
      else el.children.any? ? children(el, width) : Ansi.word_wrap(el.value.to_s, width)
      end
    end

    # A top-level HTML block's lines in the text, up to the next block's
    def source(text, el, after)
      lines = text.lines
      from = el.options[:location].to_i
      to = after&.options&.dig(:location) || (lines.size + 1)
      return html(el) unless from.positive? && to > from
      lines[(from - 1)...(to - 1)].join.rstrip
    end

    # HTML as written, highlighted, its lines wrapped rather than indented
    def html_block(source, width)
      return [] if source.strip.empty?
      @highlighter.lines(source, language: "html").flat_map { Ansi.hard_wrap(it, width) }
    end

    # HTML kramdown has parsed, back to its source, as near as it can tell
    def html(el)
      case el.type
      when :html_element
        tag = open_tag(el)
        void?(el) ? tag : "#{tag}#{el.children.map { html(it) }.join}</#{el.value}>"
      when :text, :codespan then el.value.to_s
      when :xml_comment, :comment then ""
      else el.children.map { html(it) }.join
      end
    end

    def open_tag(el) = "<#{el.value}#{el.attr.map { |name, value| value.empty? ? " #{name}" : %( #{name}="#{value}") }.join}>"

    def void?(el) = Kramdown::Parser::Html::Constants::HTML_ELEMENTS_WITHOUT_BODY.include?(el.value)

    def children(el, width)
      el.children.reject { it.type == :blank }.flat_map { block(it, width) }
    end

    def code(el, width)
      language = el.options[:lang] || el.attr["class"].to_s[/language-(\S+)/, 1]
      @highlighter.lines(el.value, language: language).flat_map { Ansi.hard_wrap("  #{it}", width) }
    end

    def list(el, width)
      start = el.options[:first_list_number] || 1
      el.children.each_with_index.flat_map do |item, index|
        marker = (el.type == :ul) ? "• " : "#{start + index}. "
        lines = children(item, width - marker.size)
        lines.each_with_index.map { |line, row| (row.zero? ? @t.paint(marker, :gray) : " " * marker.size) + line }
      end
    end

    def table(el, width)
      rows = el.children.flat_map { |section| section.children.map { |row| [section.type == :thead, row.children.map { inline(it) }] } }
      columns = rows.map { it.last.size }.max.to_i
      widths = (0...columns).map { |index| rows.map { Ansi.width(it.last[index].to_s) }.max }
      lines = rows.map do |head, cells|
        line = cells.each_with_index.map { |cell, index| Terminal.pad(cell, widths[index]) }.join("  ")
        head ? @t.paint(line, :bold) : line
      end
      lines.map { (Terminal.width_of(it) > width) ? Terminal.truncate(it, width) : it }
    end

    def inline(el) = el.children.map { span(it) }.join

    def span(el)
      case el.type
      when :text then el.value.tr("\n", " ")
      when :em then @t.paint(inline(el), :italic)
      when :strong then @t.paint(inline(el), :bold)
      when :codespan then @t.paint(el.value, :cyan)
      when :a then link(el)
      when :img then image(el)
      when :html_element then inline_html(el)
      when :br then "\n"
      when :smart_quote then SMART_QUOTES.fetch(el.value, "'")
      when :typographic_sym then SYMBOLS.fetch(el.value, "")
      when :entity then el.value.char
      when :math then el.value
      else el.children.any? ? inline(el) : el.value.to_s
      end
    end

    # As written, ![alt](url "title"), linked to the URL
    def image(el)
      title = %( "#{el.attr["title"]}") if el.attr["title"]
      @t.link(@t.paint("![#{el.attr["alt"]}](#{el.attr["src"]}#{title})", :gray), target(el.attr["src"]))
    end

    # Its tags as written and dimmed, with what's between them rendered
    def inline_html(el)
      return @t.paint(open_tag(el), :gray) if void?(el)
      "#{@t.paint(open_tag(el), :gray)}#{inline(el)}#{@t.paint("</#{el.value}>", :gray)}"
    end

    # As an OSC 8 hyperlink, with the URL after it when it's not the text
    def link(el)
      href = el.attr["href"].to_s
      text = inline(el)
      linked = @t.link(@t.paint(text, :underline), target(href))
      if text == href || href.empty? || !@t.tty?
        if @t.tty?
          linked
        else
          ((text == href) ? text : "#{text} (#{href})")
        end
      else
        "#{linked} #{@t.paint(href, :gray)}"
      end
    end
  end
end
