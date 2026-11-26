require "kramdown"
require "kramdown-parser-gfm"

module RbbotCli
  # A message's Markdown, for a terminal, as kramdown reads GitHub's: each
  # top-level block as its lines, wrapped to the width, so the session can
  # tell the blocks a streaming message has finished from the one still
  # growing
  class Markdown
    SMART_QUOTES = {lsquo: "‘", rsquo: "’", ldquo: "“", rdquo: "”"}
    SYMBOLS = {hellip: "…", mdash: "—", ndash: "–", laquo: "«", raquo: "»", laquo_space: "« ", raquo_space: " »"}

    def initialize(terminal, highlighter)
      @t = terminal
      @highlighter = highlighter
    end

    # [[line, ...], ...], a list of lines for each block
    def blocks(text, width)
      root = Kramdown::Document.new(text.to_s, input: "GFM", hard_wrap: false, auto_ids: false, smart_quotes: "apos,apos,quot,quot").root
      root.children.reject { it.type == :blank }.map { block(it, width) }.reject(&:empty?)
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
      when :html_element, :xml_comment, :comment then el.children.any? ? children(el, width) : []
      else el.children.any? ? children(el, width) : Ansi.word_wrap(el.value.to_s, width)
      end
    end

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
      when :img then @t.paint("[#{el.attr["alt"].to_s.empty? ? "image" : el.attr["alt"]}] #{el.attr["src"]}", :gray)
      when :br then "\n"
      when :smart_quote then SMART_QUOTES.fetch(el.value, "'")
      when :typographic_sym then SYMBOLS.fetch(el.value, "")
      when :entity then el.value.char
      when :math then el.value
      else el.children.any? ? inline(el) : el.value.to_s
      end
    end

    # As an OSC 8 hyperlink, with the URL after it when it's not the text
    def link(el)
      href = el.attr["href"].to_s
      text = inline(el)
      linked = @t.link(@t.paint(text, :underline), href)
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
