module RbbotCli
  # The bottom of the terminal, redrawn in place: what's still changing,
  # the input and the status line. Lines written above it are written once
  # and scroll into tmux's history like any program's output; only the
  # region is ever redrawn, with relative cursor moves, never the
  # alternate screen.
  class Screen
    def initialize(out, terminal)
      @out = out
      @t = terminal
      @region = []
      @cursor_row = 0
      @width = terminal.width
    end

    # Writes lines above the region for good, then the region, with the
    # cursor at [row, column] in it
    def draw(lines, region, cursor)
      width = @t.width
      row, column = cursor
      tallest = [@t.height - 1, 1].max
      row -= [region.size - tallest, 0].max
      region = region.last(tallest)
      buffer = +"\e[?25l"
      buffer << up(rows_above_cursor(width)) << "\r\e[J"
      lines.each { buffer << it << "\e[0m\r\n" }
      buffer << region.join("\e[0m\r\n") << "\e[0m"
      row = row.clamp(0, [region.size - 1, 0].max)
      buffer << up(region.size - 1 - row) << "\r"
      buffer << "\e[#{column}C" if column.positive?
      buffer << "\e[?25h"
      @out.write(buffer)
      @out.flush
      @region = region
      @cursor_row = row
      @width = width
    end

    # Clears the region, for the program to write below it as it ends
    def clear
      @out.write("#{up(rows_above_cursor(@t.width))}\r\e[J")
      @out.flush
      @region = []
      @cursor_row = 0
    end

    # Writes everything again from a clear screen, and tmux's history of
    # the pane cleared, so it matches what's chosen (Ctrl+O, Ctrl+L)
    def reset
      system("tmux", "clear-history", *(ENV["TMUX_PANE"] ? ["-t", ENV["TMUX_PANE"]] : []), out: File::NULL, err: File::NULL) if ENV["TMUX"]
      @out.write("\e[H\e[2J\e[3J")
      @out.flush
      @region = []
      @cursor_row = 0
    end

    private

    def up(rows) = rows.positive? ? "\e[#{rows}A" : ""

    # The rows from the region's top to the cursor, as the terminal shows
    # them now: a resize may have rewrapped them
    def rows_above_cursor(width)
      @region.first(@cursor_row).sum { |line| [(Terminal.width_of(line) - 1) / [width, 1].max + 1, 1].max }
    end
  end
end
