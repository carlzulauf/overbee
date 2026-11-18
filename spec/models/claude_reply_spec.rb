require "rails_helper"
require "support/claude_stubs"

# A Claude chat's reply, end to end: the fake claude replays a stream
# recorded from the real one, and calls rbbot's tools through the real
# bridge, socket and Rbbot::McpServer, which run the scripts for real, here
RSpec.describe ClaudeReply do
  include ActiveJob::TestHelper

  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:project) { hosts(:local).projects.create!(key: "scratch", directory: directory) }
  let(:config_dir) { claude_config_dir }
  let(:server) { claude_server(config_dir) }
  let(:model) { claude_model(server) }
  # Probed already, so the examples don't run the probe
  let(:environment) { { "hostname" => "local", "os" => "Linux", "kernel" => "Linux", "ruby" => "ruby 4", "user" => "carl", "home" => Dir.home, "directory" => directory, "time" => "now", "skills" => {} } }
  let(:chat) { project.chats.create!(llm_model: model, environment: environment, auto_run: true) }

  # The server's made signed in, before any example changes the fake
  before { chat }
  after { FileUtils.rm_rf(directory) }

  def ask(content, stream, **options)
    claude_replies(config_dir, stream, **options)
    chat.ask!(content)
    reply
  end

  def reply
    ClaudeReply.new(chat.reload).run
    chat.reload
  end

  def replies = chat.messages.where(role: "assistant").to_a

  def claude_call = claude_calls(config_dir).find { |call| call["argv"].first == "-p" }

  def gone?(pid)
    Process.kill(0, pid)
    false
  rescue Errno::ESRCH
    true
  end

  # What the block gives, once it's something, which it should be soon
  def until_true
    Timeout.timeout(10) do
      loop do
        value = yield
        break value if value
        sleep 0.05
      end
    end
  end

  # The reply, in a thread of its own, as its job's is, so the example can
  # answer it from its own
  def start(content, stream, **options)
    claude_replies(config_dir, stream, **options)
    chat.ask!(content)
    @thread = Thread.new { ClaudeReply.new(Chat.find(chat.id)).run }
  end

  def finish
    expect(@thread.join(10)).to be_truthy
    chat.reload
  end

  # The call waiting on me, once one is
  def waiting_call(except: nil)
    until_true { chat.tool_calls.where(status: "waiting", decision: nil).where.not(id: except).first }
  end

  # Nothing's left going when an example fails part way
  after do
    next unless @thread&.alive?
    ChatReply.stop(chat.id)
    @thread.join(10)
  end

  it "records a plain answer, with its token figures, from the message's final usage" do
    ask("What's the capital of France?", :plain)

    expect(chat).to have_attributes(status: "idle", error: nil)
    expect(replies.sole).to have_attributes(content: "Paris.", thinking: nil, llm_model_name: "claude-sonnet-5-5", interrupted: false,
      input_tokens: 2 + 1346, output_tokens: 6, cached_tokens: 0, context_tokens: 1354, context_length: 1_000_000)
    expect(replies.sole.first_token_at).to be_present
  end

  it "sends claude my message, with rbbot's prompt, in the chat's own directory, with only what it needs of the environment" do
    ENV["ANTHROPIC_API_KEY"] = "sk-ant-api-secret"
    ask("What's the capital of France?", :plain)

    call = claude_call
    expect(JSON.parse(call["stdin"])).to eq("type" => "user", "message" => { "role" => "user", "content" => "What's the capital of France?" })
    expect(call["argv"].each_cons(2).to_h).to include("--model" => "claude-sonnet-5-5")
    expect(call["argv"][call["argv"].index("--system-prompt") + 1]).to include("You are rbbot", "- Working directory: #{directory}")
    expect(call["env"].keys).to match_array(%w(HOME USER LANG PATH CLAUDE_CONFIG_DIR DISABLE_AUTOUPDATER
      CLAUDE_CODE_DISABLE_AUTO_MEMORY CLAUDE_CODE_DISABLE_ADVISOR_TOOL CLAUDE_CODE_DISABLE_CLAUDE_MDS))
    expect(File.directory?(ClaudeCli.chat_directory(chat.id))).to be(true)
  ensure
    ENV.delete("ANTHROPIC_API_KEY")
  end

  it "records the model's thinking, and its rate" do
    ask("Is 53 × 79 − 31 × 67 prime?", :thinking)

    expect(replies.sole).to have_attributes(content: "2110, no.", output_tokens: 44)
    expect(replies.sole.thinking).to start_with("I'm multiplying 53 by 79 and 31 by 67")
    expect(replies.sole.tokens_per_second).to be > 0
  end

  it "learns the model's context length from the result, and when the login expires" do
    model.update!(context_length: 200_000)
    ask("What's the capital of France?", :plain)

    expect(model.reload.context_length).to eq(1_000_000)
    expect(replies.sole.context_length).to eq(1_000_000)
    expect(server.reload.account["loginExpiresAt"]).to eq("2026-12-01T00:00:00.000Z")
  end

  describe "tools" do
    it "runs a call through MCP, and records it with its script, under rbbot's name" do
      ask("What's Ruby's version?", :tool_call)

      expect(chat.status).to eq("idle")
      asking, answer = replies
      call = asking.tool_calls.sole
      expect(call).to have_attributes(call_id: "toolu_01Di52AcjakZWoMLkU8Ckxgq", name: "execute_ruby", status: "done",
        arguments: { "code" => "puts RUBY_VERSION" })
      expect(call.result).to include("Exit status 0", RUBY_VERSION)
      expect(call.scripts.sole).to have_attributes(status: "ran", stdout: "#{RUBY_VERSION}\n", chat_id: chat.id, model: "claude-sonnet-5-5")
      expect(asking).to have_attributes(output_tokens: 69, input_tokens: 2 + 662 + 703, cached_tokens: 703)
      expect(answer.content).to eq("Ruby version is 4.0.9.")
    end

    it "runs parallel calls one after the other" do
      ask("Print 6*7 and the platform, at once", :parallel)

      calls = replies.first.tool_calls
      expect(calls.map { |call| [call.arguments["code"], call.status] }).to eq([["puts 6*7", "done"], ["puts RUBY_PLATFORM", "done"]])
      expect(calls.first.result).to include("42")
      expect(calls.second.result).to include(RUBY_PLATFORM)
      expect(chat.scripts.map(&:stdout)).to eq(["42\n", "#{RUBY_PLATFORM}\n"])
      expect(replies.last.content).to start_with("The first call printed 42")
    end

    it "waits for a call's tool_use to be read before running it" do
      claude_replies(config_dir, :tool_call)
      chat.ask!("What's Ruby's version?")
      reply = ClaudeReply.new(chat.reload)
      allow(reply).to receive(:register_call).and_wrap_original do |original, *arguments|
        sleep 0.5
        original.call(*arguments)
      end
      reply.run

      expect(chat.reload.status).to eq("idle")
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: include("Exit status 0"))
    end

    it "doesn't run a call whose tool_use it never reads" do
      stub_const("ClaudeReply::CALL_WAIT", 0.2)
      claude_replies(config_dir, :tool_call)
      chat.ask!("What's Ruby's version?")
      reply = ClaudeReply.new(chat.reload)
      allow(reply).to receive(:register_call)
      expect(Rails.logger).to receive(:error).with(/claude called execute_ruby \(toolu_01Di52AcjakZWoMLkU8Ckxgq\), which its stream didn't have/)
      reply.run

      expect(chat.reload.status).to eq("idle")
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: "Error: execute_ruby couldn't be matched to a call of the model's, so it wasn't run.")
      expect(chat.scripts).to be_empty
    end

    it "gives the model a bad call's error, and goes on" do
      ask("Run something", :tool_call, tool_input: {})

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: "Error: execute_ruby needs code.")
    end

    it "records a call Claude Code answered itself, as when it refuses one" do
      ask("Run something", :tool_call, refuse: "Permission to use mcp__rbbot__execute_ruby has been denied.")

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: "Permission to use mcp__rbbot__execute_ruby has been denied.")
      expect(chat.scripts).to be_empty
    end

    it "stops a model that keeps making bad calls" do
      ask("Run something", :tool_call, tool_input: {}, rounds: 5)

      expect(chat).to have_attributes(status: "failed", error: "The model made 3 bad tool calls in a row, so it was stopped.")
      expect(chat.tool_calls.map(&:status)).to eq(%w(done done done))
      expect(gone?(claude_call["pid"])).to be(true)
    end

    it "stops a model that runs tools for too long" do
      stub_const("ChatReply::ROUNDS", 2)
      ask("Go", :tool_call, tool_input: { code: "puts 1" }, rounds: 4)

      expect(chat).to have_attributes(status: "failed", error: include("ran 2 rounds of tools"))
      expect(chat.tool_calls.map(&:status)).to eq(%w(done done stopped))
      expect(chat.tool_calls.last.result).to eq("The reply failed before it ran.")
      expect(chat.scripts.count).to eq(2)
    end
  end

  describe "the init check" do
    it "stops claude when it offers a tool that isn't rbbot's" do
      ask("Hi", :plain, extra_tool: "Bash")

      expect(chat).to have_attributes(status: "failed", error: "claude offered the model tools that aren't rbbot's (Bash), so it was stopped.")
      expect(replies).to be_empty
      expect(gone?(claude_call["pid"])).to be(true)
    end

    it "stops claude when an API key reached it" do
      ask("Hi", :plain, api_key_source: "ANTHROPIC_API_KEY")
      expect(chat).to have_attributes(status: "failed", error: include("An API key reached claude", %("ANTHROPIC_API_KEY")))
    end

    it "stops claude when the model calls a tool that isn't rbbot's, later" do
      ask("Hi", :tool_call, rename_tool_use: "mcp__claude_ai_Trello__trelloSearch")

      expect(chat).to have_attributes(status: "failed", error: include("mcp__claude_ai_Trello__trelloSearch, which isn't one of rbbot's tools"))
      expect(chat.tool_calls).to be_empty
    end
  end

  describe "failing" do
    it "says why claude's turn failed, though its subtype is success" do
      ask("Hi", :expired_login)

      expect(chat).to have_attributes(status: "failed", error: start_with("Failed to authenticate: OAuth session expired"))
      expect(replies).to be_empty
    end

    it "asks again whether it's signed in when it isn't, and says how to sign in" do
      sign_out_claude(config_dir)
      ask("Hi", :error_result)

      expect(chat.error).to eq("Not logged in · Please run /login. To sign in, run #{server.login_command} in a terminal here, then send a message to go on.")
      expect(server.reload).to be_signed_out
    end

    it "says how claude ended, when it ends before its result" do
      ask("Hi", :plain, exit: { status: 3, stderr: "Error: it broke\n" })
      expect(chat).to have_attributes(status: "failed", error: "claude exited with status 3 before it finished: Error: it broke")
    end

    it "says when claude can't be found" do
      allow(Rails.configuration.x).to receive(:claude_path).and_return("/nonexistent/claude")
      ask("Hi", :plain)
      expect(chat).to have_attributes(status: "failed", error: "Couldn't find claude at /nonexistent/claude. Is Claude Code installed?")
    end

    it "needs a model that can be used" do
      model.update!(enabled: false)
      ask("Hi", :plain)
      expect(chat).to have_attributes(status: "failed", error: include("claude-sonnet-5-5", "Pick another"))
    end
  end

  describe "approval" do
    before { chat.update!(auto_run: false) }

    it "waits on me for a script, then runs it once I approve" do
      start("What's Ruby's version?", :tool_call)
      call = waiting_call

      expect(call.question).to eq("Run this script?\n\n```ruby\nputs RUBY_VERSION\n```")
      expect(chat.reload.status).to eq("waiting")
      expect(Script.count).to eq(0)
      expect { expect(chat.decide!(call, "run")).to be(true) }.not_to have_enqueued_job(ChatReplyJob)
      finish

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(call.reload).to have_attributes(status: "done", decision: "run", result: include("Exit status 0", RUBY_VERSION))
      expect(call.scripts.sole).to have_attributes(status: "ran", stdout: "#{RUBY_VERSION}\n")
      expect(claude_tool_results(config_dir).sole["content"]).to include(RUBY_VERSION)
      expect(replies.last.content).to eq("Ruby version is 4.0.9.")
    end

    it "tells the model why I rejected one, and records the script declined, as a RubyLLM chat does" do
      start("What's Ruby's version?", :tool_call)
      chat.decide!(waiting_call, "reject", "Print 2")
      finish

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.sole).to have_attributes(status: "done", decision: "reject", reason: "Print 2", result: "The script wasn't run: Print 2.")
      expect(Script.sole).to have_attributes(status: "declined", note: "Print 2", tool_call_id: chat.tool_calls.sole.id)
      expect(claude_tool_results(config_dir).sole).to include("content" => "The script wasn't run: Print 2.")
    end

    it "asks about parallel calls one after the other" do
      start("Print 6*7 and the platform, at once", :parallel)
      first = waiting_call
      expect(chat.tool_calls.map(&:status)).to eq(%w(waiting pending))

      chat.decide!(first, "run")
      second = waiting_call(except: first.id)
      expect(first.reload).to have_attributes(status: "done", result: include("42"))
      expect(chat.reload.status).to eq("waiting")
      chat.decide!(second, "run")
      finish

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.map(&:status)).to eq(%w(done done))
      expect(chat.scripts.map(&:stdout)).to eq(["42\n", "#{RUBY_PLATFORM}\n"])
    end

    it "answers a call with the rejection when I send a message instead, and leaves the chat to the next reply" do
      start("What's Ruby's version?", :tool_call)
      call = waiting_call
      pid = claude_call["pid"]
      claude_replies(config_dir, :plain)
      expect { chat.reload.ask!("Never mind. What's the capital of France?") }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      finish

      expect(chat).to have_attributes(status: "generating", error: nil)
      expect(call.reload).to have_attributes(status: "stopped", result: "I sent a message instead of answering.")
      expect(call.scripts.sole).to have_attributes(status: "declined", note: "I sent a message instead of answering.")
      expect(claude_tool_results(config_dir).sole["content"]).to eq("The script wasn't run: I sent a message instead of answering.")
      expect(replies.sole).not_to be_interrupted
      expect(gone?(pid)).to be(true)
      expect(ChatReply.running?(chat.id)).to be(false)

      reply
      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(chat.messages.map { |message| [message.role, message.content.to_s.first(20)] }).to eq(
        [["user", "What's Ruby's versio"], ["assistant", ""], ["user", "Never mind. What's t"], ["assistant", "Paris."]])
      expect(JSON.parse(claude_calls(config_dir).select { |run| run["argv"].first == "-p" }.last["stdin"]).dig("message", "content"))
        .to eq("Never mind. What's the capital of France?")
    end

    it "stops waiting when I press Stop" do
      start("What's Ruby's version?", :tool_call)
      call = waiting_call
      chat.reload.stop!
      finish

      expect(chat.status).to eq("interrupted")
      expect(call.reload).to have_attributes(status: "stopped", result: "Stopped before it ran.")
      expect(call.scripts.sole).to have_attributes(status: "declined", note: "Stopped")
      expect(gone?(claude_call["pid"])).to be(true)
      expect(ChatReply.running?(chat.id)).to be(false)
    end

    it "gives up waiting when Claude Code does, and runs nothing later" do
      start("What's Ruby's version?", :tool_call, abandon: 1)
      call = waiting_call
      finish

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(call.reload).to have_attributes(status: "stopped", result: "MCP error -32001: Request timed out")
      expect(call.scripts.sole).to have_attributes(status: "declined", note: "MCP error -32001: Request timed out")
      expect(chat.decide!(call, "run")).to be(false)
      expect(Script.count).to eq(1)
      expect(replies.last.content).to eq("Ruby version is 4.0.9.")
    end
  end

  describe "stopping" do
    it "stops claude, keeping what came" do
      claude_replies(config_dir, :thinking, hang: true)
      chat.ask!("Is it prime?")
      thread = Thread.new { reply }
      until_true { Message.where(chat: chat, role: "assistant").exists? && claude_call }
      expect(ChatReply.stop(chat.id)).to be(true)
      thread.join(10)

      expect(chat.reload.status).to eq("interrupted")
      expect(replies.sole).to be_interrupted
      expect(gone?(claude_call["pid"])).to be(true)
      expect(ChatReply.running?(chat.id)).to be(false)
    end

    it "stops a running script" do
      start("Sleep", :tool_call, tool_input: { code: "sleep 30" })
      until_true { Script.where(status: "running").exists? }
      chat.reload.stop!
      finish

      expect(chat.status).to eq("interrupted")
      expect(Script.sole.status).to eq("stopped")
      expect(chat.tool_calls.sole).to have_attributes(status: "stopped", result: start_with("Stopped after"))
      expect(replies.sole).not_to be_interrupted
      expect(gone?(claude_call["pid"])).to be(true)
    end

    it "stops a script I approved" do
      chat.update!(auto_run: false)
      start("Sleep", :tool_call, tool_input: { code: "sleep 30" })
      chat.decide!(waiting_call, "run")
      until_true { Script.where(status: "running").exists? }
      chat.reload.stop!
      finish

      expect(chat.status).to eq("interrupted")
      expect(chat.tool_calls.sole).to have_attributes(status: "stopped", decision: "run", result: start_with("Stopped after"))
      expect(gone?(claude_call["pid"])).to be(true)
    end
  end

  describe "ChatReplyJob" do
    it "replies through claude for a Claude model, and RubyLLM otherwise" do
      expect(ClaudeReply).to receive(:new).with(chat).and_return(instance_double(ClaudeReply, run: nil))
      ChatReplyJob.perform_now(chat.id)

      ollama = ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) }
      chat.update!(llm_model: ollama.llm_models.create!(model_id: "qwen3:30b", enabled: true))
      expect(ChatReply).to receive(:new).with(chat).and_return(instance_double(ChatReply, run: nil))
      ChatReplyJob.perform_now(chat.id)
    end
  end
end
