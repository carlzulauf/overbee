# What claude_reply_spec.rb and spec/models/claude_reply/ share: a Claude
# chat's reply, end to end. The fake claude replays a stream recorded from
# the real one, and calls rbbot's tools through the real bridge, socket
# and Rbbot::McpServer, which run the scripts for real, here. Split across
# files so parallel_rspec can run them at once.
require "support/host_ruby"
require "support/claude_stubs"

RSpec.shared_context "a Claude reply" do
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
end
