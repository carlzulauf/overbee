require "rails_helper"

RSpec.describe HistorySearch do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:other) { hosts(:local).projects.create!(key: "other", directory: "/src/other") }
  let(:chat) { project.chats.create! }

  def script(source, stdout: "", tool: "execute_ruby", **attributes)
    Script.create!(tool:, status: "ran", source:, source_run: source, stdout:, exit_status: 0, host_name: "local", directory: "/tmp", **attributes)
  end

  def search(query, **options) = described_class.new(query, **options).hits(limit: 10)

  def found(query, **options) = search(query, **options).map { [it.kind, it.record.id] }

  it "finds messages, thinking, scripts and tool calls, ranked together, each with a snippet" do
    said = chat.messages.create!(role: "assistant", content: "The frobnicator lives in lib/frob.rb", thinking: "Where's the frobnicator? frobnicator!")
    ran = script(%(puts "frobnicator"), stdout: "frobnicator frobnicator frobnicator", chat:)
    call = said.tool_calls.create!(call_id: "c1", name: "read_file", arguments: {"path" => "lib/frob.rb"}, result: "class Frobnicator; end")

    hits = search("frobnicator")
    expect(hits.map { [it.kind, it.record] }).to eq([["script", ran], ["thinking", said], ["message", said], ["tool", call]])
    expect(hits.first.snippet).to include("**frobnicator**")
    expect(hits).to all(have_attributes(chat:))
  end

  it "matches words as prefixes, needs every one, and takes any query" do
    found = script(%(Dir.glob("**/*.rb").each { |path| puts path }))
    script(%(puts "glob"))
    expect(found("glo each")).to eq([["script", found.id]])
    expect { search('"unbalanced -not: OR (x* NEAR') }.not_to raise_error
    expect(search("  ")).to be_empty
  end

  it "leaves out overbee's own scripts, compactions' summaries, and execute_ruby's and its own calls" do
    script("puts 'probing'", tool: "probe")
    chat.messages.create!(role: "compaction", content: "We were probing")
    message = chat.messages.create!(role: "assistant", content: "")
    message.tool_calls.create!(call_id: "c1", name: "execute_ruby", arguments: {"code" => "puts 'probing'"})
    message.tool_calls.create!(call_id: "c2", name: "search_history", arguments: {"query" => "probing"}, result: "probing")
    expect(search("probing")).to be_empty
  end

  it "keeps the index in step with edits and deletions" do
    message = chat.messages.create!(role: "assistant", content: "first draft")
    message.update!(content: "final answer", thinking: "pondering")
    expect(found("draft")).to be_empty
    expect(found("final")).to eq([["message", message.id]])
    expect(found("pondering")).to eq([["thinking", message.id]])

    record = script(%(puts "before"))
    record.update!(stdout: "afterwards")
    expect(found("afterwards")).to eq([["script", record.id]])

    call = message.tool_calls.create!(call_id: "c1", name: "web_search", arguments: {"query" => "zebra"})
    call.update!(result: "Zebras are striped")
    expect(found("striped")).to eq([["tool", call.id]])

    message.destroy!
    record.destroy!
    expect(search("final")).to be_empty
    expect(search("pondering")).to be_empty
    expect(search("striped")).to be_empty
    expect(search("afterwards")).to be_empty
  end

  it "narrows by kinds, chats and time" do
    old = chat.messages.create!(role: "user", content: "the widget", created_at: 3.days.ago)
    new = chat.messages.create!(role: "assistant", content: "a widget", thinking: "widget again")
    elsewhere = other.chats.create!.messages.create!(role: "user", content: "widget elsewhere")
    outside = script(%(puts "widget"))

    expect(found("widget", kinds: %w[thinking])).to eq([["thinking", new.id]])
    expect(found("widget", kinds: %w[message], chats: project.chats).map(&:last)).to contain_exactly(old.id, new.id)
    expect(found("widget", chats: other.chats)).to eq([["message", elsewhere.id]])
    expect(found("widget", kinds: %w[message], since: 1.day.ago).map(&:last)).to contain_exactly(new.id, elsewhere.id)
    expect(found("widget", before: 1.day.ago)).to eq([["message", old.id]])
    expect(found("widget", kinds: %w[script])).to eq([["script", outside.id]])
    expect(found("widget", kinds: %w[script], chats: Chat.all)).to be_empty
  end

  it "orders by time when asked" do
    first = chat.messages.create!(role: "user", content: "gadget gadget gadget", created_at: 2.hours.ago)
    last = chat.messages.create!(role: "user", content: "gadget", created_at: 1.hour.ago)
    expect(found("gadget", order: :newest)).to eq([["message", last.id], ["message", first.id]])
  end
end
