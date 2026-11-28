RSpec.describe RbbotCli::SystemPrompt do
  let(:prompt) do
    instructions = "You are rbbot.\n\n## Environment\n\n- Host: frix"
    {
      "project" => {"key" => "overbee", "machine" => "frix"}, "chat" => nil, "model" => "qwen3.6-35b", "context_length" => 262_144,
      "instructions" => instructions,
      "tools" => [{"name" => "execute_ruby"}],
      "pieces" => [
        {"name" => "instructions", "text" => "You are rbbot.\n", "source" => "lib/rbbot/instructions.md.erb", "chars" => 15, "pieces" => []},
        {"name" => "environment", "text" => "## Environment\n\n- Host: frix", "source" => "lib/rbbot/probe.rb", "chars" => 28, "pieces" => []},
        {"name" => "tool execute_ruby", "text" => '{"name":"execute_ruby"}', "source" => "lib/rbbot/tools/execute_ruby.rb", "chars" => 4000,
         "pieces" => [{"name" => "extension faraday", "text" => "- Faraday", "source" => "lib/rbbot/ext/faraday.rb", "chars" => 9, "pieces" => []}]}
      ]
    }
  end
  let(:client) { double(get: prompt) }

  def run(tty: true, **options)
    out = terminal(tty: tty, width: 90)
    described_class.new(client, out, here: {hostname: "frix", directory: "/src/overbee"}, options: double(resume: nil, model: nil, **options)).run
    out.out.string
  end

  it "shows each piece as it's sent, JSON pretty printed, under its name, source and size, then a table of them with the total against the model's context" do
    output = plain(run(json: false))
    expect(output).to include("── instructions · lib/rbbot/instructions.md.erb · 15 chars · ~4 tokens\nYou are rbbot.\n")
    expect(output).to include(%(── tool execute_ruby · lib/rbbot/tools/execute_ruby.rb · 4,000 chars · ~1,000 tokens\n{\n  "name": "execute_ruby"\n}\n))
    expect(output.lines.last(7).first(6).map(&:rstrip)).to eq([
      "overbee @frix · qwen3.6-35b, 256k context",
      "PIECE                CHARS  ~TOKENS  SOURCE",
      "instructions            15        4  lib/rbbot/instructions.md.erb",
      "environment             28        7  lib/rbbot/probe.rb",
      "tool execute_ruby    4,000    1,000  lib/rbbot/tools/execute_ruby.rb",
      "  extension faraday      9        3  lib/rbbot/ext/faraday.rb"
    ])
    expect(output).to match(/^total\s+4,044\s+1,011\s+0.4% of 256k$/)
    expect(client).to have_received(:get).with("/api/system_prompt", {hostname: "frix", directory: "/src/overbee"})
  end

  it "gives the prompt as JSON with --json" do
    expect(JSON.parse(run(json: true)).keys).to eq(%w[instructions tools pieces model context_length])
  end
end
