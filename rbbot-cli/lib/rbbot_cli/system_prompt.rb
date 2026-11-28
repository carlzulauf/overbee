module RbbotCli
  # rbbot --system-prompt: what a new chat here would give the model before
  # the conversation, or with --resume what that chat gives it, piece by
  # piece, as it's sent, with each piece's size and the file it comes from,
  # then a table of them. --json gives it as the server does.
  class SystemPrompt
    # Tokens are estimated from characters, as no tokenizer's at hand
    CHARS_PER_TOKEN = 4

    def initialize(client, terminal, here:, options:)
      @client = client
      @out = terminal
      @here = here
      @options = options
    end

    def run
      params = @options.resume ? {chat: @options.resume} : @here
      prompt = @client.get("/api/system_prompt", params.merge(model: @options.model).compact)
      if @options.json
        @out.puts JSON.pretty_generate(prompt.slice("instructions", "tools", "pieces", "model", "context_length"))
      else
        @out.puts render(prompt)
      end
    end

    def render(prompt)
      sections = prompt["pieces"].map { |piece| "#{header(piece)}\n#{self.class.readable(piece["text"]).chomp}\n" }
      [*sections, summary(prompt)].join("\n")
    end

    def self.tokens(chars) = (chars / CHARS_PER_TOKEN.to_f).ceil

    # A piece's text for reading: a tool's JSON pretty printed, and other
    # text as it is. Its size is still the server's, of the text as it's sent.
    def self.readable(text)
      return text unless text.start_with?("{", "[")
      JSON.pretty_generate(JSON.parse(text))
    rescue JSON::ParserError
      text
    end

    private

    def header(piece)
      @out.paint("── #{[piece["name"], piece["source"], size(piece["chars"])].compact.join(" · ")}", :dim)
    end

    def size(chars) = "#{number(chars)} chars · ~#{number(self.class.tokens(chars))} tokens"

    def summary(prompt)
      pieces = prompt["pieces"]
      chars = prompt["instructions"].size + pieces.select { it["name"].start_with?("tool ") }.sum { it["chars"] }
      tokens = self.class.tokens(chars)
      rows = pieces.flat_map do |piece|
        [row(piece, "")] + piece["pieces"].map { row(it, "  ") }
      end
      share = prompt["context_length"] && " #{(100.0 * tokens / prompt["context_length"]).round(1)}% of #{Lists.tokens(prompt["context_length"])}"
      rows << ["total", number(chars), number(tokens), share.to_s.strip]
      lines = [title(prompt), Table.new(["PIECE", "CHARS", "~TOKENS", "SOURCE"], rows, flex: [3, 0], right: [1, 2]).render(@out)]
      if (measured = prompt["first_reply_input_tokens"])
        lines << @out.paint("The chat's first reply took #{number(measured)} tokens, measured, with its first message.", :dim)
      end
      lines.join("\n")
    end

    def title(prompt)
      project = prompt["project"]
      model = prompt["model"] ? "#{prompt["model"]}#{", #{Lists.tokens(prompt["context_length"])} context" if prompt["context_length"]}" : "no model"
      @out.paint("#{project["key"]} @#{project["machine"]}#{" · #{prompt["chat"]}" if prompt["chat"]} · #{model}", :bold)
    end

    def row(piece, indent)
      ["#{indent}#{piece["name"]}", number(piece["chars"]), number(self.class.tokens(piece["chars"])), piece["source"].to_s]
    end

    def number(count) = count.to_s.reverse.scan(/\d{1,3}/).join(",").reverse
  end
end
