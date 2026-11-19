module RbbotCli
  # Lines with escape sequences in them, wrapped by what they show: each
  # line carries on the styles and link open at the end of the one before,
  # and closes them, so a line can be written, or redrawn, on its own
  module Ansi
    ESCAPE = /\e\[[0-9;:]*m|\e\]8;[^\e]*\e\\/
    RESET = "\e[0m"
    LINK_CLOSE = "\e]8;;\e\\"

    module_function

    # Escapes and graphemes, in order
    def tokens(text)
      text.to_s.split(/(#{ESCAPE})/o).flat_map { it.match?(/\A#{ESCAPE}\z/o) ? [it] : it.grapheme_clusters }
    end

    def escape?(token) = token.start_with?("\e")

    def width(text) = Terminal.width_of(text)

    # Words wrapped to the width, newlines kept, a word too long cut
    def word_wrap(text, width)
      width = [width, 1].max
      lines = text.to_s.split("\n", -1).flat_map do |paragraph|
        rows = [+""]
        paragraph.split(/( +)/).each do |word|
          next if word.empty?
          if word.start_with?(" ")
            rows.last << word unless rows.last.empty? || self.width(rows.last + word) > width
            next
          end
          rows << +"" if self.width(rows.last + word) > width && !rows.last.strip.empty?
          if self.width(word) > width
            hard_wrap(word, width, restyle: false).each_with_index { |piece, index| (index.zero? ? rows.last : (rows << +"").last) << piece }
          else
            rows.last << word
          end
        end
        rows.map(&:rstrip)
      end
      restyle(lines)
    end

    # Cut every width columns, whatever's there
    def hard_wrap(line, width, restyle: true)
      width = [width, 1].max
      rows = [+""]
      shown = 0
      tokens(line).each do |token|
        unless escape?(token)
          char_width = Unicode::DisplayWidth.of(token)
          if shown + char_width > width && shown.positive?
            rows << +""
            shown = 0
          end
          shown += char_width
        end
        rows.last << token
      end
      restyle ? self.restyle(rows) : rows
    end

    # Each line opened with the styles in force where it starts, and closed
    def restyle(lines)
      styles = []
      link = nil
      lines.map do |line|
        prefix = styles.join + (link || "")
        tokens(line).each do |token|
          next unless escape?(token)
          if token.start_with?("\e]8;")
            link = (token == LINK_CLOSE) ? nil : token
          elsif token == RESET || token == "\e[m"
            styles = []
          else
            styles << token
          end
        end
        suffix = (link ? LINK_CLOSE : "") + (styles.any? ? RESET : "")
        prefix + line + suffix
      end
    end
  end
end
