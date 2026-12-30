RSpec.describe RbbotCli::Lists do
  let(:now) { Time.now }
  let(:chats) do
    [
      {"slug" => "lint-the-pipelines", "title" => "Lint the pipeline's errors", "model" => "qwen3.6-35b", "status" => "generating",
       "last_message_at" => (now - 180).utc.iso8601, "project" => {"key" => "overbee", "machine" => "nax"}},
      {"slug" => "fix-the-flaky-host", "title" => "Fix the flaky host spec", "model" => nil, "model_name" => "gone:1b", "status" => "waiting",
       "last_message_at" => (now - 90_000).utc.iso8601, "project" => {"key" => "underbee", "machine" => "nax"}}
    ]
  end

  it "lists chats aligned on a terminal, marked while busy, and cut to its width, the title first" do
    output = plain(described_class.chats({"chats" => chats, "project" => {"key" => "overbee", "machine" => "nax"}}, terminal(width: 60), all: false))
    expect(output.lines.map(&:rstrip)).to eq([
      "overbee @nax",
      "SLUG                TITLE             MODEL        LAST",
      "lint-the-pipelines  Lint the pipeli…  qwen3.6-35b  3m ago  ●",
      "fix-the-flaky-host  Fix the flaky h…  gone:1b      1d ago  ?"
    ])
    expect(output.lines.map { RbbotCli::Terminal.width_of(it.chomp) }.max).to be <= 60
  end

  it "lists every project's with --all, and piped, tab separated, uncut and unmarked" do
    output = described_class.chats({"chats" => chats}, terminal(tty: false), all: true)
    expect(output.lines.first.chomp.split("\t")).to eq(["lint-the-pipelines", "Lint the pipeline's errors", "overbee @nax", "qwen3.6-35b", "3m ago", "generating"])
  end

  it "lists an agent after the chat that started it, marked, when that's listed too" do
    agent = {"slug" => "audit-routes", "title" => "Audit the routes", "model" => "sonnet", "status" => "generating", "parent" => "fix-the-flaky-host",
             "last_message_at" => (now - 60).utc.iso8601, "project" => {"key" => "underbee", "machine" => "nax"}}
    orphan = agent.merge("slug" => "orphan", "parent" => "archived-chat")
    output = described_class.chats({"chats" => [agent, *chats, orphan]}, terminal(tty: false), all: false)
    expect(output.lines.map { it.split("\t").first }).to eq(["lint-the-pipelines", "fix-the-flaky-host", "↳ audit-routes", "orphan"])
  end

  it "says when there are none, suggesting --all" do
    response = {"chats" => [], "project" => {"key" => "app", "machine" => "frix", "directory" => "/src/app"}}
    expect(described_class.chats(response, terminal, all: false)).to eq("No chats in app @frix (/src/app) yet. rbbot --list --all lists every project's.")
  end

  it "lists the models, the default starred, with their lengths and prices as overbee writes them" do
    models = [
      {"slug" => "qwen3.6-35b", "name" => "qwen3.6:35b", "server" => "frix", "context_length" => 262_144, "tools" => true, "default" => true},
      {"slug" => "deepseek-v4.1-flash", "name" => "DeepSeek V4.1 Flash", "server" => "OpenRouter", "context_length" => 1_048_576,
       "input_price" => 0.27, "output_price" => 1.2, "tools" => true, "default" => false}
    ]
    output = plain(described_class.models({"models" => models}, terminal(width: 100)))
    expect(output.lines.map(&:rstrip)).to eq([
      "   SLUG                 NAME                 SERVER      CONTEXT  IN     OUT   TOOLS",
      "*  qwen3.6-35b          qwen3.6:35b          frix        256k                  ✓",
      "   deepseek-v4.1-flash  DeepSeek V4.1 Flash  OpenRouter  1M       $0.27  $1.2  ✓"
    ])
    expect(described_class.models({"models" => models}, terminal(tty: false)).lines.first.split("\t").first(2)).to eq(["*", "qwen3.6-35b"])
  end
end
