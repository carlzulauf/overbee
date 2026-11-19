module RbbotCli
  # Columns aligned and cut to the terminal's width, the flexible columns
  # in turn, or piped, tab separated and uncut, with no header
  class Table
    GAP = 2
    MIN_FLEX = 8

    # flex: the indexes of the columns to cut, the first first; right: the
    # indexes of those aligned right, as numbers are
    def initialize(headers, rows, flex: [0], right: [])
      @headers = headers
      @rows = rows.map { |row| row.map(&:to_s) }
      @flex = Array(flex)
      @right = right
    end

    def render(terminal)
      return @rows.map { it.map(&:strip).join("\t") }.join("\n") unless terminal.tty?
      widths = (0...@headers.size).map { |index| ([@headers[index]] + @rows.map { it[index] }).map { Terminal.width_of(it) }.max }
      @flex.each do |index|
        over = widths.sum + GAP * (widths.size - 1) - terminal.width
        break unless over.positive?
        widths[index] = [widths[index] - over, [MIN_FLEX, Terminal.width_of(@headers[index])].max].max
      end
      lines = [terminal.paint(line(@headers, widths), :bold)] + @rows.map { line(it, widths) }
      lines.map { Terminal.truncate(it, terminal.width) }.join("\n")
    end

    private

    def line(cells, widths)
      cells.each_with_index.map do |cell, index|
        cell = Terminal.truncate(cell, widths[index])
        @right.include?(index) ? " " * [widths[index] - Terminal.width_of(cell), 0].max + cell : Terminal.pad(cell, widths[index])
      end.join(" " * GAP).rstrip
    end
  end
end
