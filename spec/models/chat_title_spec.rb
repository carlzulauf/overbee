require "rails_helper"
require "support/claude_stubs"
require "ruby_llm/test_helper"

RSpec.describe ChatTitle do
  include RubyLLM::TestHelper

  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }
  let(:summarizer) { server.llm_models.create!(model_id: "gemma4:12b", context_length: 32_768) }
  let(:chat) { project.chats.create!(llm_model: model) }

  # A chat with a tool call and thinking, which the summarizer isn't given
  def converse
    chat.messages.create!(role: "user", content: "Why does the pipeline's lint fail?")
    reply = chat.messages.create!(role: "assistant", content: "Let me look.", thinking: "Hmm, standardrb maybe")
    reply.tool_calls.create!(call_id: "call_1", name: "execute_ruby", arguments: {code: "puts 'secret source'"}, status: "done", result: "secret output")
    chat.messages.create!(role: "assistant", content: "A trailing comma in app/models/chat.rb.")
  end

  it "is nil with no summarizer, or nothing to summarize" do
    expect(ChatTitle.generate(chat, nil)).to be_nil
    expect(ChatTitle.generate(chat, summarizer)).to be_nil
  end

  it "gives the summarizer every message, but their thinking and tool calls" do
    converse
    prompt = ChatTitle.new(chat, summarizer).prompt
    expect(prompt).to include("<me>\nWhy does the pipeline's lint fail?\n</me>", "<rbbot>\nLet me look.\n</rbbot>",
      "<rbbot>\nA trailing comma in app/models/chat.rb.\n</rbbot>", "Start the title with one emoji", "The list is of one project's chats, app's, so don't name the project")
    expect(prompt).not_to include("standardrb", "secret")
  end

  it "keeps the first message and the last that fit the summarizer's context" do
    chat.messages.create!(role: "user", content: "First")
    20.times { |n| chat.messages.create!(role: "assistant", content: "#{n} #{"x" * 1000}") }
    summarizer.update!(context_length_override: 3_000)
    transcript = ChatTitle.new(chat, summarizer).transcript
    expect(transcript).to start_with("<me>\nFirst\n</me>\n\n[15 messages left out here]")
    expect(transcript).to end_with("19 #{"x" * 1000}\n</rbbot>")
  end

  it "asks an OpenAI-compatible summarizer, and cleans what it says" do
    converse
    stub_replies "<think>A lint bug</think>\n\nTitle: \"🧹 Fix the pipeline's lint failure.\""
    expect(ChatTitle.generate(chat, summarizer)).to eq("🧹 Fix the pipeline's lint failure")
  end

  it "asks a Claude summarizer through claude, the conversation on its stdin" do
    converse
    dir = claude_config_dir
    write = ->(answer) { File.write(File.join(dir, "fake.json"), JSON.parse(File.read(File.join(dir, "fake.json"))).merge(answer).to_json) }
    write.call("answer" => "🧹 Pipeline lint failure")
    haiku = claude_server(dir).llm_models.find_by!(model_id: "claude-haiku-5-5")
    expect(haiku).not_to be_enabled

    expect(ChatTitle.generate(chat, haiku)).to eq("🧹 Pipeline lint failure")
    call = claude_calls(dir).last
    expect(call["argv"]).to include("--model", "claude-haiku-5-5", "--no-session-persistence")
    expect(call["argv"][call["argv"].index("--tools") + 1]).to eq("")
    expect(call["stdin"]).to include("Why does the pipeline's lint fail?", "Start the title with one emoji")
    expect(call["env"]).to include("CLAUDE_CODE_DISABLE_CLAUDE_MDS" => "1")

    write.call("answer_error" => "Overloaded")
    expect { ChatTitle.generate(chat, haiku) }.to raise_error(ChatTitle::Error, /Claude Haiku 5.5 couldn't write a title: claude failed: Overloaded/)
  end

  it "cleans a title of what models put around it" do
    expect(ChatTitle.clean("**Title:** 🐛 Fix login\n\nBecause…")).to eq("🐛 Fix login")
    expect(ChatTitle.clean("# 📦 Package the app.")).to eq("📦 Package the app")
    expect(ChatTitle.clean("  \n")).to be_nil
    expect(ChatTitle.clean("🚀 #{"word " * 40}").length).to eq(Chat::TITLE_LENGTH)
  end

  it "puts a space after a title's emoji when the model left it out" do
    expect(ChatTitle.clean("🐛Fix login")).to eq("🐛 Fix login")
    expect(ChatTitle.clean("👩🏽‍💻Pair on the parser")).to eq("👩🏽‍💻 Pair on the parser")
    expect(ChatTitle.clean("🇫🇷Translate the app")).to eq("🇫🇷 Translate the app")
    expect(ChatTitle.clean("❤️Thank-you page")).to eq("❤️ Thank-you page")
    expect(ChatTitle.clean("🐛 Fix login")).to eq("🐛 Fix login")
    expect(ChatTitle.clean("Fix login")).to eq("Fix login")
  end
end
