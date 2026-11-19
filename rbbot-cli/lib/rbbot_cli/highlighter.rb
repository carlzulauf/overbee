require "rouge"

module RbbotCli
  # Code highlighted by Rouge, in its GitHub theme, light or dark as the
  # terminal's background is (RBBOT_THEME says otherwise), in true colour
  # when COLORTERM says the terminal has it, or else 256 colours
  class Highlighter
    def initialize(terminal, mode: :dark, truecolor: ENV["COLORTERM"].to_s.match?(/truecolor|24bit/i))
      @terminal = terminal
      theme = Rouge::Themes::Github.mode(mode).new
      @formatter = truecolor ? Rouge::Formatters::TerminalTruecolor.new(theme) : Rouge::Formatters::Terminal256.new(theme)
    end

    # The code's lines, highlighted, in a language Rouge knows, or by the
    # file's name, or as text
    def lines(code, language: nil, filename: nil)
      code = code.to_s.chomp
      return code.split("\n", -1) unless @terminal.tty?
      lexer = (Rouge::Lexer.find_fancy(language, code) if language.to_s.match?(/\A[\w+#.-]+\z/)) ||
        (Rouge::Lexer.guess_by_filename(filename) if filename) || Rouge::Lexers::PlainText
      lexer = lexer.new if lexer.is_a?(Class)
      @formatter.format(lexer.lex(code)).split("\n", -1)
    rescue StandardError
      code.split("\n", -1)
    end
  end
end
