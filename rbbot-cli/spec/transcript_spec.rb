RSpec.describe RbbotCli::Transcript do
  let(:out) { terminal(width: 60) }
  let(:transcript) { described_class.new(out, RbbotCli::Highlighter.new(out, truecolor: true)) }
  let(:script) { {"status" => "ran", "source" => "puts 412", "stdout" => "412\n", "exit_status" => 0, "duration" => 0.2} }
  let(:call) { {"id" => 5, "name" => "execute_ruby", "arguments" => {"code" => "puts 412"}, "status" => "done", "result" => "412", "script" => script} }
  let(:messages) do
    [
      {"id" => 1, "role" => "user", "content" => "How many?", "tool_calls" => []},
      {"id" => 2, "role" => "assistant", "content" => "", "thinking" => "Count them.", "tool_calls" => [call]},
      {"id" => 3, "role" => "assistant", "content" => "There are **412**.\n\nAll of them.", "tool_calls" => []}
    ]
  end

  def units(chat = {"status" => "idle"}, **options) = transcript.units(messages, chat, width: 60, **options)

  it "has my messages, each tool call on a line, and the reply's blocks, all final once the reply's done" do
    expect(units.map(&:key)).to eq(%w[m1 c5 m3b0 m3b1])
    expect(units.map { plain(it.lines.join("\n")) }).to eq(["❯ How many?", "▸ execute_ruby  puts 412  ✓ 0.2s", "There are 412.", "All of them."])
    expect(units.map(&:final)).to all(be(true))
  end

  it "keeps the block still streaming, and everything after what may change, from being final" do
    expect(units({"status" => "generating"}).map(&:final)).to eq([true, true, true, false])
    call["status"] = "running"
    expect(units({"status" => "generating"}, live: {5 => "41"}).map(&:final)).to eq([true, false, false, false])
  end

  it "shows where the chat was compacted as a rule across it, without the summary, final once it's done" do
    messages << {"id" => 4, "role" => "compaction", "content" => "", "model_name" => "qwen3:30b", "instructions" => "keep\nthe count",
                  "compacting" => true, "interrupted" => false, "tool_calls" => []}
    unit = units({"status" => "generating"}).last
    expect(plain(unit.lines.first)).to start_with("── compacting… by qwen3:30b: keep the count ──")
    expect(RbbotCli::Terminal.width_of(unit.lines.first)).to eq(60)
    expect(unit.final).to be(false)

    messages.last["compacting"] = false
    expect(plain(units.last.lines.first)).to start_with("── compacted by qwen3:30b: keep the count ──")
    expect(units.last.final).to be(true)
    messages.last["interrupted"] = true
    expect(plain(units.last.lines.first)).to start_with("── compaction stopped by qwen3:30b")
  end

  it "says why overbee compacted the chat by itself" do
    messages << {"id" => 4, "role" => "compaction", "content" => "", "model_name" => "qwen3:30b", "trigger" => "mid_reply",
                  "trigger_tokens" => 405_000, "compacting" => false, "interrupted" => false, "tool_calls" => []}
    expect(plain(units.last.lines.first)).to start_with("── compacted mid-reply, at 405k, by qwen3:30b ──")
    messages.last.merge!("trigger" => "before_message", "trigger_tokens" => 402_118)
    expect(plain(units.last.lines.first)).to start_with("── compacted before your message, at 402k, by qwen3:30b")
    messages.last.merge!("trigger" => "overflow", "model_name" => nil)
    expect(plain(units.last.lines.first)).to start_with("── compacted when the context overflowed ──")
    messages.last["trigger"] = "manual"
    expect(plain(units.last.lines.first)).to start_with("── compacted ──")
  end

  it "shows what I've queued dimmed, wrapped, with how to take one back, and nothing when there's none" do
    queued = [{"id" => 1, "content" => "Then lint it"}, {"id" => 2, "content" => "And then run every spec in the suite, and fix whatever fails"}]
    lines = transcript.queued(queued, width: 30)
    expect(lines.map { plain(it) }).to eq(["❯ Then lint it", "❯ And then run every spec in", "  the suite, and fix whatever", "  fails",
      "  queued until the model's done · ↑ takes the last back"])
    expect(lines.first).to include("\e[")
    expect(transcript.queued([], width: 30)).to eq([])
  end

  it "shows tool calls whole, and the thinking, with Ctrl+O" do
    transcript.show_tools = true
    shown = units
    expect(shown.map(&:key)).to eq(%w[m1 m2t c5 m3b0 m3b1])
    box = shown[2].lines.map { plain(it) }
    expect(box.first).to start_with("╭─ execute_ruby ─ ✓ 0.2s ─")
    expect(box).to include("│ puts 412", "│ 412")
    expect(shown[2].lines[1]).to include("\e[38;2;")
  end

  it "shows a call waiting on me whole, whatever's chosen, saying how to answer it" do
    call.merge!("status" => "waiting", "decision" => nil, "script" => nil)
    unit = units({"status" => "waiting"})[1]
    expect(unit.final).to be(false)
    expect(unit.lines.map { plain(it) }).to include("│ Enter runs it. Esc rejects it, with what's typed as the", "│ reason.")
  end
end
