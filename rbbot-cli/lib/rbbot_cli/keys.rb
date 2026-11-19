module RbbotCli
  # The keys in what the terminal sends, in raw mode: each a symbol, or
  # [:text, string] for what's typed or pasted (bracketed paste, taken
  # whole). A lone Esc is told from the start of a sequence by nothing
  # following it within ESC_WAIT, which the caller waits out before #flush.
  class Keys
    ESC_WAIT = 0.05
    SEQUENCES = {
      "\e[A" => :up, "\e[B" => :down, "\e[C" => :right, "\e[D" => :left,
      "\eOA" => :up, "\eOB" => :down, "\eOC" => :right, "\eOD" => :left,
      "\e[H" => :home, "\e[F" => :end, "\eOH" => :home, "\eOF" => :end,
      "\e[1~" => :home, "\e[4~" => :end, "\e[7~" => :home, "\e[8~" => :end, "\e[3~" => :delete,
      "\e[13;2u" => :newline, "\e[13;2~" => :newline, "\e\r" => :newline, "\e\n" => :newline,
      "\e[1;5C" => :word_right, "\e[1;5D" => :word_left, "\ef" => :word_right, "\eb" => :word_left,
    }
    CONTROLS = {
      "\r" => :enter, "\n" => :newline, "\x7f" => :backspace, "\b" => :backspace, "\x03" => :ctrl_c, "\x04" => :ctrl_d,
      "\x0f" => :ctrl_o, "\x0c" => :ctrl_l, "\x01" => :home, "\x05" => :end, "\x15" => :kill_line, "\x17" => :kill_word,
      "\x02" => :left, "\x06" => :right, "\x10" => :up, "\x0e" => :down, "\t" => [:text, "  "],
    }
    PASTE_START = "\e[200~"
    PASTE_END = "\e[201~"

    def initialize
      @buffer = +"".b
    end

    # Bytes read, as keys; anything that may be the start of more is kept
    def feed(bytes)
      @buffer << bytes.b
      keys = []
      while (key = take)
        keys << key
      end
      keys
    end

    def pending_escape? = @buffer == "\e".b

    # A lone Esc, once nothing has followed it
    def flush
      return [] unless pending_escape?
      @buffer.clear
      [:esc]
    end

    private

    def take
      return if @buffer.empty?
      text = @buffer.dup.force_encoding(Encoding::UTF_8)
      if text.start_with?(PASTE_START)
        finish = text.index(PASTE_END) or return
        @buffer = text[(finish + PASTE_END.size)..].b
        return [:paste, text[PASTE_START.size...finish].scrub.gsub("\r\n", "\n").tr("\r", "\n")]
      end
      if text.start_with?("\e")
        return if text == "\e"
        SEQUENCES.each_key do |sequence|
          next unless text.start_with?(sequence)
          @buffer = text[sequence.size..].b
          return SEQUENCES[sequence]
        end
        # A sequence not known, or not finished
        if (match = text.match(/\A\e(\[[0-9;?<>]*[ -\/]*[@-~]|O.|.)/m))
          @buffer = text[match[0].size..].b
          return :unknown
        end
        return
      end
      char = text[0]
      unless char.valid_encoding?
        # the rest of a character is still to come
        return if @buffer.bytesize < 4
        @buffer = @buffer.byteslice(1..)
        return :unknown
      end
      @buffer = text[1..].b
      CONTROLS.fetch(char) { char.ord < 32 ? :unknown : [:text, char] }
    end
  end
end
