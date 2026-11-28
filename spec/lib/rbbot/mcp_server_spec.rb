require "rails_helper"

# These drive a real socket, as bin/rbbot-mcp-bridge would. Dir.mktmpdir keeps
# the socket's path short, under the ~100 bytes a Unix socket's path can be.
RSpec.describe Rbbot::McpServer do
  let(:root) { Dir.mktmpdir("mcp") }
  let(:directory) { File.join(root, "overbee") }
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory: root) }
  let(:handler) { nil }

  before { allow(context).to receive(:skills).and_return(Rbbot::SkillCatalog.new({}, built_in: Pathname(root).join("none"))) }

  after do
    @client&.close
    @server&.close
    FileUtils.rm_rf(root)
  end

  def server = @server ||= described_class.new(context, call: handler, directory:).start

  def client = @client ||= UNIXSocket.new(server.path)

  def send_line(line) = client.write(line, "\n")

  def answer = JSON.parse(Timeout.timeout(5) { client.gets })

  def request(method, params = nil, id: 1)
    send_line({jsonrpc: "2.0", id:, method:, params:}.compact.to_json)
    answer
  end

  it "answers initialize with the protocol version asked for" do
    expect(request("initialize", {protocolVersion: "2025-03-26", capabilities: {}})).to eq(
      "jsonrpc" => "2.0", "id" => 1,
      "result" => {"protocolVersion" => "2025-03-26", "capabilities" => {"tools" => {}}, "serverInfo" => {"name" => "rbbot", "version" => "1"}}
    )
    expect(request("initialize", id: 2).dig("result", "protocolVersion")).to eq("2025-06-18")
  end

  it "lists rbbot's tools in MCP's shape" do
    tools = request("tools/list")["result"]["tools"]
    expect(tools.map { |tool| tool["name"] }).to eq(Rbbot::Tools.available(context).map(&:name))
    concurrent = tools.select { |tool| tool.dig("annotations", "readOnlyHint") }.map { |tool| tool["name"] }
    expect(concurrent).to eq(%w[execute_ruby read_file search_scripts])
    expect(tools.find { |tool| tool["name"] == "execute_ruby" }).to include(
      "description" => a_string_including("argv array"),
      "inputSchema" => {"type" => "object", "properties" => {"code" => {"type" => "string", "description" => "The Ruby script"}}, "required" => ["code"]}
    )
  end

  context "with a handler" do
    let(:calls) { [] }
    let(:handler) do
      ->(*call) {
        calls << call
        (call.first == "bad") ? "Error: no good." : "ran #{call.first}"
      }
    end

    it "hands it each call's name, arguments and _meta" do
      reply = request("tools/call", {name: "execute_ruby", arguments: {code: "puts 1"}, _meta: {"claudecode/toolUseId" => "toolu_1"}})
      expect(reply).to eq("jsonrpc" => "2.0", "id" => 1, "result" => {"content" => [{"type" => "text", "text" => "ran execute_ruby"}], "isError" => false})
      expect(calls).to eq([["execute_ruby", {"code" => "puts 1"}, {"claudecode/toolUseId" => "toolu_1"}]])
    end

    it "gives empty arguments and _meta when they're left out" do
      request("tools/call", {name: "read_file"})
      expect(calls).to eq([["read_file", {}, {}]])
    end

    it "marks a result that starts with Error: as an error" do
      expect(request("tools/call", {name: "bad"})["result"]).to eq("content" => [{"type" => "text", "text" => "Error: no good."}], "isError" => true)
    end

    it "answers requests in order, one at a time" do
      send_line({jsonrpc: "2.0", id: 1, method: "tools/call", params: {name: "first"}}.to_json)
      send_line({jsonrpc: "2.0", id: 2, method: "tools/call", params: {name: "second"}}.to_json)
      expect([answer, answer].map { |reply| [reply["id"], reply.dig("result", "content", 0, "text")] }).to eq([[1, "ran first"], [2, "ran second"]])
    end
  end

  context "with a handler that raises" do
    let(:handler) { ->(*) { raise ArgumentError, "it broke" } }

    it "tells the model, and goes on" do
      expect(Rails.logger).to receive(:error).with(/MCP server's execute_ruby call failed: ArgumentError: it broke/)
      expect(request("tools/call", {name: "execute_ruby"})["result"]).to eq("content" => [{"type" => "text", "text" => "Error: it broke"}], "isError" => true)
      expect(request("ping", id: 2)).to eq("jsonrpc" => "2.0", "id" => 2, "result" => {})
      expect(server.error).to be_nil
    end
  end

  # As ActiveRecord::StatementInvalid's can be, from SQLite, with the SQL in it
  context "with a handler that raises with a binary message" do
    let(:handler) { ->(*) { raise ArgumentError, "bad \xEF\xBF bytes \x89PNG #{"x" * 5000}".b } }

    it "tells the model what it can of it, and goes on" do
      allow(Rails.logger).to receive(:error)
      text = request("tools/call", {name: "read_file"}).dig("result", "content", 0, "text")
      expect(text).to start_with("Error: bad \uFFFD bytes \uFFFDPNG xxx").and(end_with("..."))
      expect(text.length).to eq("Error: ".length + described_class::MESSAGE_LIMIT)
      expect(request("ping", id: 2)["result"]).to eq({})
      expect(server.error).to be_nil
    end
  end

  context "with a handler that returns binary text" do
    let(:handler) { ->(*) { "\x89PNG\r\n\x00".b } }

    it "passes it on as UTF-8" do
      expect(request("tools/call", {name: "read_file"}).dig("result", "content", 0, "text")).to eq("\uFFFDPNG\r\n\u0000")
    end
  end

  context "with a handler that returns an image" do
    let(:handler) { ->(*) { Rbbot::Image.new(path: "shot.png", media_type: "image/png", bytes: 28_238, width: 1100, height: 700, data: "iVBORw0KGgo=") } }

    it "gives it as image content, after its line of text" do
      expect(request("tools/call", {name: "read_file"})["result"]).to eq(
        "content" => [{"type" => "text", "text" => "Image: shot.png (PNG, 1100×700, 27.6 KB)"}, {"type" => "image", "data" => "iVBORw0KGgo=", "mimeType" => "image/png"}],
        "isError" => false
      )
    end
  end

  it "answers a request it can't with an internal error, and goes on" do
    allow(Rbbot::Tools).to receive(:available).and_raise(RuntimeError, "no tools")
    expect(Rails.logger).to receive(:error).with(/MCP server's answer failed: RuntimeError: no tools/)
    expect(request("tools/list", id: 3)).to eq("jsonrpc" => "2.0", "id" => 3, "error" => {"code" => -32603, "message" => "Internal error: no tools"})
    expect(request("ping", id: 4)).to eq("jsonrpc" => "2.0", "id" => 4, "result" => {})
    expect(server.error).to be_nil
  end

  it "answers a request whose answer can't be written as JSON with an internal error" do
    allow(Rails.logger).to receive(:error)
    allow(Rbbot::Tools).to receive(:available).and_return([double(to_mcp: {name: "\xEF".b})])
    expect(request("tools/list")["error"]).to include("code" => -32603, "message" => a_string_starting_with("Internal error:"))
    expect(request("ping", id: 2)["result"]).to eq({})
  end

  it "calls rbbot's tools by default" do
    reply = request("tools/call", {name: "nope", arguments: {}})
    expect(reply.dig("result", "content", 0, "text")).to start_with("Error: there's no tool named \"nope\"")
    expect(reply.dig("result", "isError")).to be(true)
  end

  it "says when a method isn't there" do
    expect(request("resources/list")).to eq("jsonrpc" => "2.0", "id" => 1, "error" => {"code" => -32601, "message" => "Method not found"})
  end

  it "doesn't answer a notification" do
    send_line({jsonrpc: "2.0", method: "notifications/initialized"}.to_json)
    expect(request("ping", id: 7)["id"]).to eq(7)
  end

  it "answers a line that isn't JSON with a parse error" do
    send_line("{not json")
    expect(answer).to eq("jsonrpc" => "2.0", "id" => nil, "error" => {"code" => -32700, "message" => "Parse error"})
    expect(request("ping")["result"]).to eq({})
  end

  it "answers calls made at once at once, each answer a whole line" do
    gate = Queue.new
    @handler = ->(name, _arguments, _meta) {
      gate.pop if name == "slow"
      "ran #{name}"
    }
    @server = described_class.new(context, call: @handler, directory:).start
    send_line({jsonrpc: "2.0", id: 1, method: "tools/call", params: {name: "slow", arguments: {}}}.to_json)
    send_line({jsonrpc: "2.0", id: 2, method: "tools/call", params: {name: "quick", arguments: {}}}.to_json)
    expect(answer).to include("id" => 2, "result" => include("content" => [{"type" => "text", "text" => "ran quick"}]))
    gate << true
    expect(answer).to include("id" => 1, "result" => include("content" => [{"type" => "text", "text" => "ran slow"}]))
  end

  it "takes another connection once one has gone, as when Claude Code starts the bridge again" do
    request("ping")
    @client.close
    @client = UNIXSocket.new(server.path)
    expect(request("ping", id: 2)).to eq("jsonrpc" => "2.0", "id" => 2, "result" => {})
    expect(server.error).to be_nil
  end

  it "ends quietly when closed, connected or not" do
    request("ping")
    client.close
    thread = server.instance_variable_get(:@thread)
    server.close
    expect(thread.join(5)).to eq(thread)
    expect(server.error).to be_nil
  end

  it "keeps what went wrong when it fails" do
    allow(JSON).to receive(:generate).and_raise(RuntimeError, "unwritable")
    allow(Rails.logger).to receive(:error)
    send_line({jsonrpc: "2.0", id: 1, method: "ping"}.to_json)
    server.instance_variable_get(:@thread).join(5)
    expect(server.error).to have_attributes(message: "unwritable")
    expect(Rails.logger).to have_received(:error).with(/MCP server failed: RuntimeError: unwritable/)
  end

  it "removes the socket when closed, whether connected or not, more than once" do
    request("ping")
    path = server.path
    server.close
    expect(File.exist?(path)).to be(false)
    expect(client.gets).to be_nil
    expect { server.close }.not_to raise_error

    unconnected = described_class.new(context, directory:).start
    expect(File.socket?(unconnected.path)).to be(true)
    unconnected.close
    expect(File.exist?(unconnected.path)).to be(false)
  end

  describe "the socket's directory" do
    it "is only mine, with a random name in it" do
      expect(File.dirname(server.path)).to eq(directory)
      expect(File.stat(directory).mode & 0o777).to eq(0o700)
      expect(server.path).not_to eq(described_class.new(context, directory:).start.tap(&:close).path)
    end

    it "is tightened if it was left looser" do
      FileUtils.mkdir_p(directory)
      File.chmod(0o755, directory)
      server
      expect(File.stat(directory).mode & 0o777).to eq(0o700)
    end

    it "won't be a link" do
      FileUtils.mkdir_p(File.join(root, "elsewhere"))
      File.symlink(File.join(root, "elsewhere"), directory)
      expect { server }.to raise_error(/isn't a directory of mine/)
    end

    it "is under XDG_RUNTIME_DIR, or the temporary directory without it" do
      stub_const("ENV", ENV.to_h.merge("XDG_RUNTIME_DIR" => "/run/user/1000"))
      expect(described_class.directory).to eq("/run/user/1000/overbee")
      stub_const("ENV", ENV.to_h.except("XDG_RUNTIME_DIR"))
      expect(described_class.directory).to eq(File.join(Dir.tmpdir, "overbee-#{Process.uid}"))
    end
  end
end
