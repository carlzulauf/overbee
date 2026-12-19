require "rails_helper"

RSpec.describe ChatStatusComponent, type: :component do
  let(:chat) { hosts(:local).projects.create!(key: "app", directory: "/src/app").chats.create! }

  def status_line
    render_inline(described_class.new(chat: chat.reload)).at_css(".chat-status")
  end

  it "is the chat's own line to replace, carrying its version" do
    line = status_line
    expect(line["id"]).to eq(described_class.target(chat))
    expect(line["data-status"]).to eq(chat.status)
    expect(line["data-version"].to_i).to eq(chat.broadcast_version)
  end

  it "says what the chat's doing" do
    chat.update!(status: "waiting")
    expect(status_line.text).to include("Waiting for your approval")

    chat.update!(status: "failed", error: "Out of memory")
    expect(status_line.at_css(".text-error").text).to eq("Failed: Out of memory")

    chat.update!(status: "idle", error: nil)
    expect(status_line.text.strip).to be_empty
  end

  it "has the last reply's rate and context, warning colored once the context's nearly full, with the chat's average" do
    chat.messages.create!(role: "assistant", content: "Done", output_tokens: 10, tokens_per_second: 41.4,
      context_tokens: 120_000, context_length: 131_072)

    stats = status_line.at_css(".chat-stats")
    expect(stats.text).to eq("41 tok/s · 120k / 128k")
    expect(stats.at_css(".text-warning").text).to eq("120k / 128k")
    expect(stats["data-tip"]).to eq("Average 41 tok/s over the chat")
  end

  it "says, over the context, when the chat's compacted by itself" do
    server = ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) }
    chat.update!(llm_model: server.llm_models.create!(model_id: "qwen", enabled: true, context_length: 1_000_000))
    chat.messages.create!(role: "assistant", content: "Done", output_tokens: 10, context_tokens: 120_000, context_length: 1_000_000)
    title = -> { status_line.at_css(".chat-stats [title]")["title"] }

    expect(title.call).to eq("Context: the last request and its reply, of the model's length; compacts at 400k")
    chat.update!(auto_compact: false)
    expect(title.call).to eq("Context: the last request and its reply, of the model's length")
  end

  it "has no figures, nor usage windows, before a reply on another server's model" do
    expect(status_line.at_css(".chat-stats, .chat-limits")).to be_nil
  end
end
