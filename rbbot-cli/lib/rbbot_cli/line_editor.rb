module RbbotCli
  # What I'm typing: lines of text, edited where the cursor is, shown in a
  # box that grows with them. Up and Down go through its lines, then
  # through my earlier messages in the chat (history).
  class LineEditor
    attr_reader :text, :cursor
    attr_accessor :history

    def initialize
      @text = +""
      @cursor = 0
      @history = []
      @browsing = nil
    end

    def empty? = @text.empty?

    def clear
      replace("")
      @browsing = nil
    end

    # Puts text in to be edited, as if typed, with the cursor at its end
    def edit(text)
      @browsing = nil
      replace(text)
    end

    def insert(string)
      chars.insert(@cursor, *string.grapheme_clusters).then { set(it, @cursor + string.grapheme_clusters.size) }
    end

    def backspace
      return if @cursor.zero?
      set(chars.tap { it.delete_at(@cursor - 1) }, @cursor - 1)
    end

    def delete
      set(chars.tap { it.delete_at(@cursor) }, @cursor) if @cursor < chars.size
    end

    def left = (@cursor = [@cursor - 1, 0].max)
    def right = (@cursor = [@cursor + 1, chars.size].min)
    def home = (@cursor = line_start)
    def end_of_line = (@cursor = line_end)

    def word_left
      @cursor -= 1 while @cursor.positive? && chars[@cursor - 1].match?(/\s/)
      @cursor -= 1 while @cursor.positive? && !chars[@cursor - 1].match?(/\s/)
    end

    def word_right
      @cursor += 1 while @cursor < chars.size && chars[@cursor].match?(/\s/)
      @cursor += 1 while @cursor < chars.size && !chars[@cursor].match?(/\s/)
    end

    # Ctrl+U: back to the line's start
    def kill_line
      start = line_start
      set(chars.tap { it.slice!(start...@cursor) }, start)
    end

    # Ctrl+W: the word before the cursor
    def kill_word
      finish = @cursor
      word_left
      set(chars.tap { it.slice!(@cursor...finish) }, @cursor)
    end

    def up
      return move_line(-1) if line_start.positive?
      browse(+1)
    end

    def down
      return move_line(+1) if line_end < chars.size
      browse(-1)
    end

    # The box's lines, at an inner width, and where the cursor is in them
    def render(width)
      width = [width, 1].max
      rows = []
      cursor = [0, 0]
      offset = 0
      (@text.empty? ? [""] : @text.split("\n", -1)).each do |line|
        graphemes = line.grapheme_clusters
        pieces = wrap(graphemes, width)
        pieces.each_with_index do |piece, index|
          start = offset + pieces.first(index).sum(&:size)
          if @cursor >= start && @cursor <= start + piece.size && (index == pieces.size - 1 || @cursor < start + piece.size)
            cursor = [rows.size, Terminal.width_of(piece.first(@cursor - start).join)]
          end
          rows << piece.join
        end
        offset += graphemes.size + 1
      end
      [rows, cursor]
    end

    private

    def chars = @text.grapheme_clusters

    def set(graphemes, cursor)
      @text = graphemes.join
      @cursor = cursor.clamp(0, graphemes.size)
    end

    def replace(text)
      @text = +text
      @cursor = text.grapheme_clusters.size
    end

    def line_start
      index = @cursor
      index -= 1 while index.positive? && chars[index - 1] != "\n"
      index
    end

    def line_end
      index = @cursor
      index += 1 while index < chars.size && chars[index] != "\n"
      index
    end

    def move_line(direction)
      column = @cursor - line_start
      if direction.negative?
        @cursor = line_start - 1
        @cursor = [line_start + column, line_end].min
      else
        @cursor = line_end + 1
        @cursor = [line_start + column, line_end].min
      end
    end

    # The newest first; past the newest back to what was being typed
    def browse(step)
      return if @history.empty?
      @draft = @text if @browsing.nil?
      index = (@browsing || -1) + step
      if index.negative?
        @browsing = nil
        replace(@draft || "")
      elsif index < @history.size
        @browsing = index
        replace(@history[-1 - index])
      end
    end

    def wrap(graphemes, width)
      return [[]] if graphemes.empty?
      rows = [[]]
      graphemes.each do |char|
        rows << [] if Terminal.width_of((rows.last + [char]).join) > width
        rows.last << char
      end
      rows
    end
  end
end
