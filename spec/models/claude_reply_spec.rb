require "rails_helper"
require "support/host_ruby"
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
  let(:environment) { {"hostname" => "local", "os" => "Linux", "kernel" => "Linux", "ruby" => "ruby 4", "user" => "carl", "home" => Dir.home, "directory" => directory, "time" => "now", "skills" => {}} }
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

  # Each reply's claude, in a config directory, and what one was given
  def claude_runs(dir = config_dir) = claude_calls(dir).select { |call| call["argv"].first == "-p" }
  def sent(run = claude_runs.last) = JSON.parse(run["stdin"]).dig("message", "content")
  def resumed(run = claude_runs.last) = run["argv"].each_cons(2).to_h["--resume"]
  def model_flag(run = claude_runs.last) = run["argv"].each_cons(2).to_h["--model"]

  def session_file(id = chat.reload.claude_session_id, dir = config_dir)
    ClaudeCli.session_path(dir, ClaudeCli.chat_directory(chat.id), id)
  end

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
    expect(JSON.parse(call["stdin"])).to eq("type" => "user", "message" => {"role" => "user", "content" => "What's the capital of France?"})
    expect(call["argv"].each_cons(2).to_h).to include("--model" => "claude-sonnet-5-5", "--effort" => "medium")
    expect(call["argv"][call["argv"].index("--system-prompt") + 1]).to include("You are rbbot", "- Working directory: #{directory}", "Use mcp__rbbot__read_file to read a file")
    expect(call["env"].keys).to match_array(%w[HOME USER LANG PATH CLAUDE_CONFIG_DIR DISABLE_AUTOUPDATER
      CLAUDE_CODE_DISABLE_AUTO_MEMORY CLAUDE_CODE_DISABLE_ADVISOR_TOOL CLAUDE_CODE_DISABLE_CLAUDE_MDS DISABLE_AUTO_COMPACT DISABLE_COMPACT])
    expect(File.directory?(ClaudeCli.chat_directory(chat.id))).to be(true)
  ensure
    ENV.delete("ANTHROPIC_API_KEY")
  end

  it "gives the model the images I attached with my message, and leaves the rest to read_attachment" do
    png = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b + [1100, 700].pack("NN") + "\x08\x02\x00\x00\x00 pixels".b
    project.uploads.attach(io: StringIO.new(png), filename: "shot.png", content_type: "image/png", identify: false)
    project.uploads.attach(io: StringIO.new("a log"), filename: "app.log", content_type: "text/plain", identify: false)
    shot, log = project.uploads.includes(:blob).order(:id).to_a
    content = "What's wrong here?\n#{Attachments.attached_line(shot)}\n#{Attachments.attached_line(log)}\n"
    ask(content, :plain)

    expect(sent).to eq([
      {"type" => "text", "text" => content},
      {"type" => "text", "text" => "Image: shot.png (PNG, 1100×700, 36 Bytes), attached as attachment:#{shot.id}:"},
      {"type" => "image", "source" => {"type" => "base64", "media_type" => "image/png", "data" => [png].pack("m0")}}
    ])
    expect(replies.sole.content).to eq("Paris.")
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
        arguments: {"code" => "puts RUBY_VERSION"})
      expect(call.result).to include("Exit status 0", HostRuby.version)
      expect(call.scripts.sole).to have_attributes(status: "ran", stdout: "#{HostRuby.version}\n", chat_id: chat.id, model: "claude-sonnet-5-5")
      expect(asking).to have_attributes(output_tokens: 69, input_tokens: 2 + 662 + 703, cached_tokens: 703)
      expect(answer.content).to eq("Ruby version is 4.0.9.")
    end

    it "shows the model an image it reads, recording the call's result as its line of text" do
      png = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b + [1100, 700].pack("NN") + "\x08\x02\x00\x00\x00 pixels".b
      File.binwrite(File.join(directory, "shot.png"), png)
      ask("What's in shot.png?", :tool_call, rename_tool_use: "mcp__rbbot__read_file", tool_input: {path: "shot.png"})

      call = replies.first.tool_calls.sole
      expect(call).to have_attributes(name: "read_file", status: "done", result: "Image: shot.png (PNG, 1100×700, 36 Bytes)")
      expect(call.scripts.sole.stdout).to eq("IMAGE image/png 36 1100 700 [its base64 isn't kept]")
      # Its blocks as they came, which claude_tool_results joins as text
      given = JSON.parse(File.readlines(File.join(config_dir, "tool_results.jsonl")).sole)
      expect(given["content"]).to eq([
        {"type" => "text", "text" => "Image: shot.png (PNG, 1100×700, 36 Bytes)"},
        {"type" => "image", "data" => [png].pack("m0"), "mimeType" => "image/png"}
      ])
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
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: "Error: mcp__rbbot__execute_ruby needs code.")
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
      expect(chat.tool_calls.map(&:status)).to eq(%w[done done done])
      expect(gone?(claude_call["pid"])).to be(true)
    end

    it "lets a model run as many rounds of tools as it likes" do
      ask("Go", :tool_call, tool_input: {code: "puts 1"}, rounds: 30)

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.map(&:status)).to eq(%w[done] * 30)
      expect(chat.scripts.count).to eq(30)
    end
  end

  describe "a message I queue while it replies" do
    def queue_and_reply(content, stream)
      claude_replies(config_dir, stream)
      chat.ask!("What's Ruby's version?")
      chat.queue!(content)
      reply
    end

    def transcript = chat.messages.map { [it.role, it.content] }

    # What was written to claude after my first message
    def written = File.readlines(File.join(config_dir, "stdin.jsonl")).map { JSON.parse(it).dig("message", "content") }

    it "is written to claude as a call ends, so the model has it with the round's results" do
      queue_and_reply("Then lint it", :tool_call)

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(written).to eq(["Then lint it"])
      expect(transcript).to eq([["user", "What's Ruby's version?"], ["assistant", ""], ["user", "Then lint it"], ["assistant", "Ruby version is 4.0.9."]])
      expect(replies.first.tool_calls.sole).to have_attributes(status: "done")
      expect(chat.queued_messages).to be_empty
      expect(claude_runs.size).to eq(1)
      expect(chat.claude_session_message_id).to eq(chat.messages.last.id)
    end

    it "is answered in another turn of the same claude, once the model's answered" do
      queue_and_reply("And Spain's?", :plain)

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(written).to eq(["And Spain's?"])
      expect(transcript).to eq([["user", "What's Ruby's version?"], ["assistant", "Paris."], ["user", "And Spain's?"], ["assistant", "Paris."]])
      expect(chat.queued_messages).to be_empty
      expect(claude_runs.size).to eq(1)
    end

    it "isn't written to claude once I've cancelled it" do
      claude_replies(config_dir, :tool_call)
      chat.ask!("What's Ruby's version?")
      chat.queue!("Then lint it").destroy!
      reply

      expect(chat.status).to eq("idle")
      expect(File.exist?(File.join(config_dir, "stdin.jsonl"))).to be(false)
      expect(chat.messages.where(role: "user").count).to eq(1)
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

    it "goes on when the model calls an rbbot tool without the prefix, which Claude Code refuses, and runs nothing" do
      ask("What's Ruby's version?", :tool_call, rename_tool_use: "execute_ruby")

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(chat.tool_calls).to be_empty
      given = JSON.parse(File.readlines(File.join(config_dir, "tool_results.jsonl")).sole)
      expect(given).to include("is_error" => true, "content" => "<tool_use_error>Error: No such tool available: execute_ruby</tool_use_error>")
      expect(replies.last.content).to eq("Ruby version is 4.0.9.")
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
      expect([chat.messages.pluck(:api_cost_usd).compact, chat.claude_session_cost_usd]).to eq([[], nil])
    end

    it "says how claude ended, when it ends before its result" do
      ask("Hi", :plain, exit: {status: 3, stderr: "Error: it broke\n"})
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
      expect(call.reload).to have_attributes(status: "done", decision: "run", result: include("Exit status 0", HostRuby.version))
      expect(call.scripts.sole).to have_attributes(status: "ran", stdout: "#{HostRuby.version}\n")
      expect(claude_tool_results(config_dir).sole["content"]).to include(HostRuby.version)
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
      expect(chat.tool_calls.map(&:status)).to eq(%w[waiting pending])

      chat.decide!(first, "run")
      second = waiting_call(except: first.id)
      expect(first.reload).to have_attributes(status: "done", result: include("42"))
      expect(chat.reload.status).to eq("waiting")
      chat.decide!(second, "run")
      finish

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.map(&:status)).to eq(%w[done done])
      expect(chat.scripts.map(&:stdout)).to eq(["42\n", "#{RUBY_PLATFORM}\n"])
    end

    it "runs the next calls on their own once I turn auto-run on mid-reply" do
      start("Print 6*7 and the platform, at once", :parallel)
      first = waiting_call
      chat.update!(auto_run: true)
      chat.decide!(first, "run")
      finish

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.map { [it.status, it.decision] }).to eq([["done", "run"], ["done", nil]])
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

      # The session has the rejection, and goes on with my message alone
      expect(chat.reload).to have_attributes(claude_session_id: "00000000-0000-4000-8000-000000000002", claude_session_message_id: call.message_id)
      reply
      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(chat.messages.map { |message| [message.role, message.content.to_s.first(20)] }).to eq(
        [["user", "What's Ruby's versio"], ["assistant", ""], ["user", "Never mind. What's t"], ["assistant", "Paris."]]
      )
      expect(resumed).to eq("00000000-0000-4000-8000-000000000002")
      expect(sent).to eq("Never mind. What's the capital of France?")
      expect(chat.claude_session_message_id).to eq(replies.last.id)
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
      start("Sleep", :tool_call, tool_input: {code: "sleep 30"})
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
      start("Sleep", :tool_call, tool_input: {code: "sleep 30"})
      chat.decide!(waiting_call, "run")
      until_true { Script.where(status: "running").exists? }
      chat.reload.stop!
      finish

      expect(chat.status).to eq("interrupted")
      expect(chat.tool_calls.sole).to have_attributes(status: "stopped", decision: "run", result: start_with("Stopped after"))
      expect(gone?(claude_call["pid"])).to be(true)
    end
  end

  describe "sessions" do
    let(:session_id) { "00000000-0000-4000-8000-000000000002" }

    it "keeps the session claude was in, with its account and the last message it's seen" do
      ask("What's Ruby's version?", :tool_call)

      expect(chat).to have_attributes(claude_session_id: session_id, claude_model_server: server, claude_session_message_id: replies.last.id)
      expect(File.exist?(session_file)).to be(true)
      expect(resumed).to be_nil
    end

    it "resumes it on the same account, with the chat's model now, and gives it my message alone" do
      ask("What's Ruby's version?", :tool_call)
      chat.update!(llm_model: claude_model(server, model_id: "claude-opus-5-5"))
      ask("Which model are you, and what did the tool say?", :resume_other_model)

      expect(chat).to have_attributes(status: "idle", claude_session_id: session_id, claude_session_message_id: replies.last.id)
      expect(resumed).to eq(session_id)
      expect(model_flag).to eq("claude-opus-5-5")
      expect(sent).to eq("Which model are you, and what did the tool say?")
      expect(replies.last).to have_attributes(llm_model_name: "claude-opus-5-5", content: start_with("I'm Claude Opus 5.5"))
      expect(File.readlines(session_file).size).to eq(2)
    end

    it "keeps what each reply would have cost on the API, from the session's total, on its last message" do
      ask("What's Ruby's version?", :tool_call)
      expect(replies.map(&:api_cost_usd)).to eq([nil, 0.0040228])
      chat.update!(llm_model: claude_model(server, model_id: "claude-opus-5-5"))
      ask("Which model are you, and what did the tool say?", :resume_other_model)

      expect(replies.last.api_cost_usd).to be_within(1e-9).of(0.014044)
      expect(chat.claude_session_cost_usd).to eq(0.0180668)
    end

    it "starts a new session on another account, with the conversation so far, a long result cut to its ends" do
      ask("What's Ruby's version?", :tool_call)
      asking, answer = replies
      call = asking.tool_calls.sole
      call.update!(result: "#{"a" * 1500}#{"b" * 3000}#{"c" * 1500}")
      work_dir = claude_config_dir
      work = claude_server(work_dir)
      chat.update!(llm_model: claude_model(work))
      claude_replies(work_dir, :plain)
      chat.ask!("And the capital of France?")
      reply

      expect(chat).to have_attributes(status: "idle", claude_session_id: "00000000-0000-4000-8000-000000000001", claude_model_server: work)
      run = claude_runs(work_dir).sole
      expect(resumed(run)).to be_nil
      expect(sent(run)).to eq(<<~TEXT.chomp)
        The conversation so far, carried over from another model or session:

        <previous_conversation>
        <message role="user">
        What's Ruby's version?
        </message>

        <message role="assistant">
        <tool_call name="mcp__rbbot__execute_ruby">
        <arguments>{"code":"puts RUBY_VERSION"}</arguments>
        <result>
        #{"a" * 1500}#{"b" * 500}
        [… 2000 characters cut …]
        #{"b" * 500}#{"c" * 1500}
        </result>
        </tool_call>
        </message>

        <message role="assistant">
        #{answer.content}
        </message>
        </previous_conversation>

        And the capital of France?
      TEXT
    end

    it "starts a new session, with the conversation so far, when the session's file is gone" do
      ask("What's Ruby's version?", :tool_call)
      File.delete(session_file)
      ask("And the capital of France?", :plain)

      expect(chat).to have_attributes(status: "idle", claude_session_id: "00000000-0000-4000-8000-000000000001")
      expect(resumed).to be_nil
      expect(sent).to start_with("The conversation so far, carried over from another model or session:\n\n<previous_conversation>\n")
        .and end_with("</previous_conversation>\n\nAnd the capital of France?")
    end

    it "is forgotten, with the chat kept, when its server's deleted" do
      ask("What's Ruby's version?", :tool_call)
      server.destroy!
      expect(chat.reload).to have_attributes(claude_session_id: session_id, claude_model_server_id: nil, llm_model: nil)
      expect(chat.messages.count).to eq(3)
    end

    it "starts a new session when claude can't find the one it's resuming, though its file is there" do
      ask("What's Ruby's version?", :tool_call)
      ask("And the capital of France?", :plain, lose_session: true)

      expect(chat).to have_attributes(status: "idle", error: nil, claude_session_id: "00000000-0000-4000-8000-000000000001")
      lost, fresh = claude_runs.last(2)
      expect(resumed(lost)).to eq(session_id)
      expect(sent(lost)).to eq("And the capital of France?")
      expect(resumed(fresh)).to be_nil
      expect(sent(fresh)).to include("<previous_conversation>", "puts RUBY_VERSION").and end_with("And the capital of France?")
      expect(replies.last.content).to eq("Paris.")
      expect([replies.last.api_cost_usd, chat.claude_session_cost_usd]).to eq([0.005448, 0.005448])
    end

    it "is left for RubyLLM to rebuild from the records on another server's model, and told what it missed when the chat's back" do
      ask("What's Ruby's version?", :tool_call)
      openrouter = ModelServer.new(name: "OpenRouter", base_url: "https://openrouter.ai/api/v1", kind: "openrouter", api_key: "or-key")
        .tap { |openrouter| openrouter.save!(validate: false) }
      chat.update!(llm_model: openrouter.llm_models.create!(model_id: "deepseek/deepseek-v3.2", enabled: true))
      chunks = [{role: "assistant", content: "Still 4.0.9."}, {}].each_with_index.map do |delta, index|
        {id: "gen-1", model: "deepseek/deepseek-v3.2", choices: [{index: 0, delta: delta, finish_reason: ("stop" if index == 1)}],
         usage: ({prompt_tokens: 50, completion_tokens: 5} if index == 1)}.compact
      end
      body = nil
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions")
        .with { |request| body = JSON.parse(request.body) }
        .to_return(status: 200, headers: {"Content-Type" => "text/event-stream"}, body: chunks.map { |chunk| "data: #{chunk.to_json}\n\n" }.join + "data: [DONE]\n\n")
      chat.ask!("And on OpenRouter?")
      ChatReply.new(chat.reload).run

      expect(chat.reload).to have_attributes(status: "idle", error: nil)
      expect(replies.last).to have_attributes(content: "Still 4.0.9.", llm_model_name: "deepseek/deepseek-v3.2")
      messages = body["messages"]
      expect(messages.map { |message| message["role"] }).to eq(%w[developer user assistant tool assistant user])
      call = chat.tool_calls.sole
      expect(messages[2]["tool_calls"]).to eq([{"id" => call.call_id, "type" => "function",
                                                "function" => {"name" => "execute_ruby", "arguments" => %({"code":"puts RUBY_VERSION"})}}])
      expect(messages[3]).to include("tool_call_id" => call.call_id, "content" => call.result)
      expect(messages[4]["content"]).to eq("Ruby version is 4.0.9.")

      chat.update!(llm_model: model)
      ask("And back on Claude?", :resume_other_model)
      expect(chat.status).to eq("idle")
      expect(resumed).to eq(session_id)
      expect(sent).to eq(<<~TEXT.chomp)
        The conversation since you last replied in this session, carried over from another model:

        <conversation_since>
        <message role="user">
        And on OpenRouter?
        </message>

        <message role="assistant">
        Still 4.0.9.
        </message>
        </conversation_since>

        And back on Claude?
      TEXT
      expect(chat.claude_session_message_id).to eq(replies.last.id)
    end
  end

  describe "compacting" do
    let(:session_id) { "00000000-0000-4000-8000-000000000002" }

    def compact(stream, instructions = nil, **options)
      claude_replies(config_dir, stream, **options)
      chat.compact!(instructions)
      reply
    end

    def compaction = chat.messages.where(role: "compaction").last

    it "only logs a compaction of Claude Code's own, which is switched off, and goes on as if it hadn't happened" do
      warnings = []
      allow(Rails.logger).to receive(:warn).and_wrap_original do |original, message|
        warnings << message
        original.call(message)
      end
      ask("What's Ruby's version?", :compact_boundary)

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(replies.map(&:content)).to eq(["", "Ruby version is 4.0.9."])
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: include("stdout"))
      expect(chat.messages.where(role: "compaction")).to be_empty
      expect(warnings.grep(/compacted its session in spite of DISABLE_AUTO_COMPACT/).size).to eq(2)
      expect(warnings.last).to include("compact_boundary", '"pre_tokens":367392')
    end

    it "asks the session it resumes for the summary, and leaves it once it's written" do
      ask("What's Ruby's version?", :tool_call)
      compact(:resume_other_model, "Mention the version")

      expect(chat).to have_attributes(status: "idle", error: nil, claude_session_id: nil, claude_model_server_id: nil,
        claude_session_message_id: nil, claude_session_cost_usd: nil)
      expect(resumed).to eq(session_id)
      expect(sent).to eq(Compaction.prompt("Mention the version"))
      expect(compaction).to have_attributes(content: start_with("I'm Claude Opus 5.5"), compacted: false, interrupted: false)
      expect(chat.messages.where(compacted: true).map(&:role)).to eq(%w[user assistant assistant])
      expect(replies.size).to eq(2)
    end

    it "refuses the model's tool calls, and records none" do
      ask("What's the capital of France?", :plain)
      compact(:tool_call)

      expect(chat.status).to eq("idle")
      expect(claude_tool_results(config_dir).sole["content"]).to include("being compacted")
      expect(chat.tool_calls).to be_empty
      expect(chat.scripts).to be_empty
      expect(compaction.content).to eq("Ruby version is 4.0.9.")
    end

    it "starts a new session for the next reply, given the summary as the conversation" do
      ask("What's Ruby's version?", :tool_call)
      compact(:resume_other_model)
      ask("And the capital of France?", :plain)

      expect(resumed).to be_nil
      expect(sent).to eq(<<~TEXT.chomp)
        The conversation so far, carried over from another model or session:

        <previous_conversation>
        #{Compaction.context(compaction.content)}
        </previous_conversation>

        And the capital of France?
      TEXT
      expect(chat.claude_session_id).to eq("00000000-0000-4000-8000-000000000001")
    end

    it "writes from the records, in a new session, when the session's too long for the model, and doesn't record claude's complaint" do
      ask("What's the capital of France?", :plain)
      compact(:plain, streams: %w[plain blocking_limit plain])

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(claude_runs.size).to eq(3)
      expect(resumed(claude_runs[1])).to eq("00000000-0000-4000-8000-000000000001")
      expect(resumed).to be_nil
      expect(sent).to start_with("The conversation so far, carried over from another model or session:\n\n<previous_conversation>\n")
        .and end_with("</previous_conversation>\n\n#{Compaction.prompt}")
      expect(compaction.content).to eq("Paris.")
      expect(chat.messages.pluck(:content)).not_to include("Prompt is too long")
    end

    it "writes in pieces, each asked on its own, when even the records are too long for the model" do
      model.update!(context_length_override: 8_192)
      ask("What's the capital of France?", :plain)
      chat.messages.create!(role: "user", content: "x " * 10_000)
      chat.messages.create!(role: "assistant", content: "y " * 10_000)
      compact(:plain, answers: ["too_long", "First.", "Second.", "Third.\n<title>🧪 In pieces</title>"])

      expect(chat).to have_attributes(status: "idle", error: nil, title: "🧪 In pieces")
      expect(compaction.content).to eq("Third.")
      expect(claude_runs.count { it["argv"].include?("stream-json") }).to eq(1)
      asks = claude_calls(config_dir).select { |call| call["argv"].first(3) == ["-p", "--output-format", "json"] }
      expect(asks.size).to eq(4)
      expect(asks.last["stdin"]).to start_with(Compaction.context("Second.")).and end_with(Compaction.prompt)
    end

    it "is written by the Claude model that wrote the last reply when the chat's moved to a model it's too long for" do
      ask("What's the capital of France?", :plain)
      ollama = ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) }
      small = ollama.llm_models.create!(model_id: "qwen3:30b", enabled: true, context_length: 4_096)
      replies.last.update!(context_tokens: 50_000)
      chat.update!(llm_model: small)
      claude_replies(config_dir, :resume_other_model)
      chat.compact!
      perform_enqueued_jobs(only: ChatReplyJob)

      expect(chat.reload).to have_attributes(status: "idle", error: nil, llm_model: small)
      expect(compaction).to have_attributes(summarizer_model: model, content: start_with("I'm Claude Opus 5.5"))
      expect(resumed).to eq("00000000-0000-4000-8000-000000000001")
      expect(model_flag).to eq("claude-sonnet-5-5")
    end

    it "interrupts claude once a round's results take the next request over the threshold, and compacts, resuming the session" do
      model.update!(auto_compact_at: 1_000)
      ask("What's Ruby's version?", :tool_call, interrupt_wait: 5)

      expect(chat.status).to eq("generating")
      expect(compaction).to have_attributes(trigger: "mid_reply", trigger_tokens: be > 1_000)
      expect(replies.size).to eq(1)
      expect(replies.sole).to have_attributes(interrupted: false)
      expect(chat.tool_calls.sole).to have_attributes(status: "done")
      interrupt = JSON.parse(File.readlines(File.join(config_dir, "stdin.jsonl")).last)
      expect(interrupt).to include("type" => "control_request", "request" => {"subtype" => "interrupt"})
      expect(chat.claude_session_id).to eq("00000000-0000-4000-8000-000000000002")

      claude_replies(config_dir, :plain)
      reply
      expect(resumed).to eq("00000000-0000-4000-8000-000000000002")
      expect(compaction.content).to eq("Paris.")
      expect(chat.messages.last).to have_attributes(role: "user", content: include("as it neared the model's context", "What's Ruby's version?"))
    end

    it "compacts the chat when claude finds the session too long for the model, without recording its complaint" do
      ask("What's the capital of France?", :plain)
      ask("And of Spain?", :blocking_limit)

      expect(chat.status).to eq("generating")
      expect(compaction).to have_attributes(trigger: "overflow", content: "")
      expect(replies.map(&:content)).to eq(["Paris."])
    end

    it "fails, saying how to go on, when the chat doesn't compact by itself" do
      chat.update!(auto_compact: false)
      ask("What's the capital of France?", :blocking_limit)

      expect(chat).to have_attributes(status: "failed",
        error: "The chat's too long for Claude Sonnet 5.5. Compact it (⋮ or /compact), or turn on auto-compaction.")
      expect(replies).to be_empty
    end

    it "gives a new session the conversation, without the compaction, when the chat has no session to resume" do
      ask("What's the capital of France?", :plain)
      File.delete(session_file)
      compact(:plain)

      expect(resumed).to be_nil
      expect(sent).to start_with("The conversation so far, carried over from another model or session:\n\n<previous_conversation>\n")
        .and end_with("</previous_conversation>\n\n#{Compaction.prompt}")
      expect(sent).not_to include("compaction")
      expect(chat.status).to eq("idle")
    end
  end

  describe "a skill typed as /name" do
    let(:skill) { File.join(directory, "skills", "tidy") }
    let(:environment) do
      super().merge("skills" => {"project" => [{"dir" => skill, "frontmatter" => "name: tidy\ndescription: Tidies things"}]})
    end

    before do
      FileUtils.mkdir_p(skill)
      File.write(File.join(skill, "SKILL.md"), "---\nname: tidy\ndescription: Tidies things\n---\nPut everything away.\n")
    end

    it "gives claude the skill before my message, recorded as a call of activate_skill, and never again" do
      ask("/tidy the desk", :plain)

      activated, answer = replies
      call = activated.tool_calls.sole
      expect(call).to have_attributes(name: "activate_skill", arguments: {"name" => "tidy"}, status: "done")
      expect(call.result).to include(%(<skill_content name="tidy">), "Put everything away.")
      expect(sent).to eq("I activated the tidy skill for this message, which gave:\n\n#{call.result.strip}\n\n/tidy the desk")
      expect(chat).to have_attributes(status: "idle", activated_skills: ["tidy"], claude_session_message_id: answer.id)

      ask("Thanks", :plain)
      expect(sent).to eq("Thanks")

      # A new session is told of it once, as the call it's recorded as
      File.delete(session_file)
      ask("Again", :plain)
      expect(sent.scan(%(<skill_content name="tidy">)).size).to eq(1)
      expect(sent).to include(%(<tool_call name="mcp__rbbot__activate_skill">\n<arguments>{"name":"tidy"}</arguments>))
    end
  end

  describe "usage limits" do
    def status_line
      Nokogiri::HTML.fragment(ApplicationController.render(ChatStatusComponent.new(chat: chat.reload), layout: false))
    end

    it "keeps each turn's windows on the server, which the chat's status line shows, warning colored past 80%" do
      ask("Hi", :plain, rate_limit: {five_hour: 0.19, seven_day: 0.85})

      expect(server.reload.usage_limits).to include("status" => "allowed", "window" => "five_hour",
        "windows" => {"five_hour" => include("used" => 0.19, "status" => "allowed"), "seven_day" => include("used" => 0.85, "status" => "allowed")})
      expect(server.usage_limits_at).to be_within(1.minute).of(Time.current)
      limits = status_line.at_css(".chat-limits")
      expect(limits.text).to eq("Session 19% · Week 85%")
      expect(limits.css(".text-warning").map(&:text)).to eq(["Week 85%"])
      expect(status_line.at_css(".chat-stats").text).to include("1k / 1M")
    end

    it "shows them on the server's page as they come" do
      claude_replies(config_dir, :plain)
      chat.ask!("Hi")
      expect { reply }.to have_broadcasted_to(server.to_gid_param).with(a_string_including("usage_limits_model_server_#{server.id}", "Session", "13% used"))
    end

    it "isn't shown for a chat on another server's model" do
      ask("Hi", :plain)
      ollama = ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |ollama| ollama.save!(validate: false) }
      chat.update!(llm_model: ollama.llm_models.create!(model_id: "qwen3:30b", enabled: true))
      expect(status_line.at_css(".chat-limits")).to be_nil
    end

    it "fails the reply when a limit's been hit, saying which, and when it resets in my time" do
      ask("Hi", :plain, rate_limit: {status: "rejected", window: "five_hour", five_hour: 1.0, resets_in: 2.hours.to_i + 60})

      resets_at = Time.zone.parse(server.reload.usage_limits["resets_at"])
      expect(resets_at).to be_within(1.minute).of(2.hours.from_now)
      expect(chat.status).to eq("failed")
      expect(chat.error).to match(/\AClaude's five-hour limit has been reached\. It resets (at|on \w+day at) \d{1,2}:\d\d [AP]M, in about 2 hours: send a message then to go on\.\z/)
      expect(chat.error).to include(resets_at.localtime.strftime("%-l:%M %p"))
      expect(chat.claude_session_id).to eq("00000000-0000-4000-8000-000000000001")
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
