require "unicode/display_width"

module RbbotCli
  # Writing to a terminal, or to a pipe: colour, widths and links only on a
  # terminal
  class Terminal
    STYLES = {
      bold: 1, dim: 2, italic: 3, underline: 4, inverse: 7,
      red: 31, green: 32, yellow: 33, blue: 34, magenta: 35, cyan: 36, gray: 90,
    }

    attr_reader :out

    def initialize(out = $stdout, tty: out.tty?, width: nil)
      @out = out
      @tty = tty
      @width = width
    end

    def tty? = @tty

    def width
      @width || (tty? && IO.console&.winsize&.last).then { (it.nil? || it.zero?) ? 80 : it }
    end

    def height
      (tty? && IO.console&.winsize&.first).then { (it.nil? || it.zero?) ? 24 : it }
    end

    def paint(text, *styles)
      return text.to_s if !tty? || styles.empty?
      "\e[#{styles.map { STYLES.fetch(it) }.join(";")}m#{text}\e[0m"
    end

    # An OSC 8 hyperlink, on a terminal
    def link(text, url)
      tty? ? "\e]8;;#{url}\e\\#{text}\e]8;;\e\\" : text.to_s
    end

    def puts(*lines) = @out.puts(*lines)
    def print(*text) = @out.print(*text)

    def self.width_of(text) = Unicode::DisplayWidth.of(strip(text.to_s))

    # Without escape sequences
    def self.strip(text) = text.gsub(/\e\[[0-9;:?]*[A-Za-z]|\e\]8;[^\e]*\e\\/, "")

    # Cut to a width, with … where it's cut
    def self.truncate(text, width)
      text = text.to_s
      return text if width_of(text) <= width
      return "" if width < 1
      cut = +""
      text.each_grapheme_cluster do |char|
        break if width_of(cut + char) > width - 1
        cut << char
      end
      "#{cut}…"
    end

    def self.pad(text, width)
      text.to_s + " " * [width - width_of(text), 0].max
    end
  end
end
