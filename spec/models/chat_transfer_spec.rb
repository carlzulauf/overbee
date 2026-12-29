require "rails_helper"

RSpec.describe ChatTransfer do
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let!(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/home/carl/projects/app") }
  let(:chat) do
    project.chats.create!(llm_model: model, title: "Count the files", slug: "count-the-files", effort: "high",
      activated_skills: ["quick-send"], claude_session_id: "session-1", last_message_at: 1.hour.ago)
  end

  before do
    allow_any_instance_of(Tmux).to receive(:sessions) { [] }
    allow_any_instance_of(Host).to receive(:tproj_projects) { [] }
    allow_any_instance_of(Host).to receive(:home) { "/home/carl" }
  end

  def add_conversation
    chat.messages.create!(role: "user", content: "How many files?")
    reply = chat.messages.create!(role: "assistant", content: "Let me count.", output_tokens: 12)
    call = reply.tool_calls.create!(call_id: "call-1", name: "execute_ruby", arguments: {"code" => "Dir['**/*'].size"}, status: "done", result: "42")
    Script.create!(tool: "execute_ruby", status: "ran", source: "Dir['**/*'].size", stdout: "42", exit_status: 0,
      host_name: "local", directory: project.directory, chat:, tool_call: call)
    chat.messages.create!(role: "assistant", content: "There are 42.")
  end

  # As it goes over the wire
  def exported = JSON.parse(described_class.export(chat).to_json)

  it "carries a chat, its messages, tool calls and scripts, into the same project on another machine" do
    add_conversation
    payload = exported
    chat.destroy! # as if this were the other overbee, its slug free
    Project.delete_all

    imported = described_class.import!(payload, host: hosts(:local))

    expect(imported.project).to have_attributes(host: hosts(:local), directory: "/home/carl/projects/app", persisted?: true)
    expect(imported).to have_attributes(title: "Count the files", slug: "count-the-files", effort: "high", llm_model: model,
      activated_skills: ["quick-send"], status: "idle", claude_session_id: nil)
    expect(imported.messages.map { [it.role, it.content] }).to eq([["user", "How many files?"], ["assistant", "Let me count."], ["assistant", "There are 42."]])
    call = imported.tool_calls.sole
    expect(call).to have_attributes(call_id: "call-1", arguments: {"code" => "Dir['**/*'].size"}, result: "42")
    expect(imported.scripts.sole).to have_attributes(tool_call: call, stdout: "42", source: "Dir['**/*'].size")
    expect(HistorySearch.new("size", kinds: %w[script]).hits(limit: 10).map(&:chat)).to include(imported)
  end

  it "maps the project's directory from one home to another's" do
    expect(exported["project"]).to eq("key" => "app", "directory" => "~/projects/app")
    expect(described_class.home_relative("/srv/app", "/home/carl")).to eq("/srv/app")
    expect(described_class.home_relative("/home/carl", "/home/carl")).to eq("~")
  end

  it "imports into a project it's given, with a slug of its own when its own is taken, and the default model when its own isn't there" do
    add_conversation
    payload = exported.deep_merge("chat" => {"model_slug" => "gone", "model_id" => "gone"})
    other = hosts(:local).projects.create!(key: "other", directory: "/src/other")

    imported = described_class.import!(payload, project: other)

    expect(imported.project).to eq(other)
    expect(imported.slug).to eq("count-the-files-2")
    expect(imported.llm_model).to eq(LlmModel.default)
    expect(chat.reload.messages.count).to eq(3)
  end

  it "won't export a chat while it's replying, or import what isn't an export" do
    chat.update!(status: "generating")
    expect { described_class.export(chat) }.to raise_error(ChatTransfer::Error, /Wait until/)
    expect { described_class.import!([], project:) }.to raise_error(ChatTransfer::Error, /isn't an exported chat/)
    expect { described_class.import!({"version" => 99}, project:) }.to raise_error(ChatTransfer::Error, /version 1/)
  end

  it "keeps a token for the machine, which it checks a sender's against" do
    Dir.mktmpdir do |home|
      allow(Dir).to receive(:home) { home }
      token = described_class.token
      expect(token).to match(/\A\h{64}\z/)
      expect(File.stat(File.join(home, ChatTransfer::TOKEN_PATH)).mode & 0o777).to eq(0o600)
      expect(described_class.token).to eq(token)
      expect(described_class.valid_token?(token)).to be(true)
      expect(described_class.valid_token?("nope")).to be(false)
      expect(described_class.valid_token?(nil)).to be(false)
    end
  end
end
