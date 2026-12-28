require "rails_helper"
require "support/mcp_test_server"

RSpec.describe Rbbot::ConnectorTool do
  include McpTestServer

  let(:url) { "https://mcp.example.test/mcp" }
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:connector) do
    stub_mcp_server(url)
    Connector.create!(name: "Test", url:, auth: "none").tap do
      it.refresh
      it.set_policies!("echo" => "allow", "write_thing" => "ask", "fails" => "allow", "structured" => "allow")
    end
  end
  let(:chat) { project.chats.create!(connector_ids: [connector.id]) }
  let(:asked) { [] }
  let(:answer) { Rbbot::Approval.approve }
  let(:auto) { false }
  let(:context) do
    Rbbot::Context.new(host: hosts(:local), directory: "/src/app", chat:, auto: -> { auto },
      approver: ->(kind, payload, _context) { asked << [kind, payload] && answer })
  end

  after { context.close_connectors }

  describe ".name_for" do
    it "is the slug and the tool's name, with anything but letters, digits, _ and - as _" do
      expect(described_class.name_for("n2", "run_query")).to eq("n2_run_query")
      expect(described_class.name_for("n2", "files.read/all")).to eq("n2_files_read_all")
    end

    it "is cut to 52 with a short hash, so Claude Code's prefix still fits in 64" do
      name = described_class.name_for("monday", "a" * 80)
      expect(name.length).to eq(52)
      expect(name).to match(/\Amonday_a+_\h{8}\z/)
      expect(described_class.name_for("monday", "a" * 81)).not_to eq(name)
    end
  end

  it "offers the chat's connectors' tools that aren't off, beside rbbot's own, as the server describes them" do
    connector.set_policies!("structured" => "off")
    names = Rbbot::Tools.available(context).map(&:name)
    expect(names).to include("execute_ruby", "test_echo", "test_write_thing", "test_fails")
    expect(names).not_to include("test_structured")

    echo = Rbbot::Tools.find("test_echo", context)
    expect(echo.description).to eq("Test's echo (an MCP server's tool): Says it back")
    expect(echo.parameters).to include("type" => "object", "required" => ["text"])
    expect(echo.parameters).not_to have_key("$schema")
    expect(echo.to_mcp).to include(annotations: {readOnlyHint: true})
    expect(Rbbot::Tools.find("test_write_thing", context).to_mcp).not_to have_key(:annotations)
  end

  it "offers none in a chat without connectors, or outside a chat" do
    expect(Rbbot::Tools.connector_tools(Rbbot::Context.new(host: hosts(:local), directory: "/src/app"))).to be_empty
    chat.update!(connector_ids: [])
    expect(Rbbot::Tools.connector_tools(Rbbot::Context.new(host: hosts(:local), directory: "/src/app", chat: chat.reload))).to be_empty
  end

  it "calls a tool on Allow without asking, and gives back its text" do
    expect(Rbbot::Tools.call("test_echo", {"text" => "hi"}, context)).to eq("echo: hi")
    expect(asked).to be_empty
  end

  context "on auto-run" do
    let(:auto) { true }

    it "still asks before calling a tool on Ask" do
      expect(Rbbot::Tools.call("test_write_thing", {"name" => "x"}, context)).to eq("wrote x")
      expect(asked).to eq([[:connector, {connector: "Test", tool: "write_thing", arguments: {"name" => "x"}}]])
      expect(Rbbot::RubyLlmTool.question(*asked.first)).to eq(%(Call Test's write_thing?\n\n```json\n{\n  "name": "x"\n}\n```))
    end
  end

  context "rejected" do
    let(:answer) { Rbbot::Approval.reject("not that one") }

    it "doesn't call it, and says why" do
      expect(Rbbot::Tools.call("test_write_thing", {"name" => "x"}, context)).to eq("The call wasn't made: not that one.")
      expect(a_request(:post, url).with { JSON.parse(it.body)["method"] == "tools/call" }).not_to have_been_made
    end
  end

  it "reads its policy afresh, so a change counts from the next call" do
    Rbbot::Tools.available(context)
    connector.set_policies!("echo" => "ask")
    Rbbot::Tools.call("test_echo", {"text" => "hi"}, context)
    expect(asked.size).to eq(1)
  end

  it "gives an error result as an error, and structured content as JSON when there's no text" do
    expect(Rbbot::Tools.call("test_fails", {}, context)).to eq("Error: that went wrong")
    expect(JSON.parse(Rbbot::Tools.call("test_structured", {}, context))).to eq("rows" => [{"n" => 1}])
  end

  it "says when the server can't be reached" do
    Rbbot::Tools.available(context)
    stub_request(:any, url).to_raise(Errno::ECONNREFUSED)
    expect(Rbbot::Tools.call("test_echo", {"text" => "hi"}, context)).to start_with("Error: Couldn't reach Test:")
  end

  it "marks the connector as needing signing in when the server turns it away, and tells the model only I can" do
    Rbbot::Tools.available(context)
    stub_mcp_server(url, token: "secret")
    expect(Rbbot::Tools.call("test_echo", {"text" => "hi"}, context)).to eq(
      "Error: Test needs signing in. Tell the user: only they can sign in, on overbee's Connectors page."
    )
    expect(connector.reload).to be_needs_sign_in
  end

  it "keeps one connection for the reply, refused once it's stopped" do
    chat
    WebMock::RequestRegistry.instance.reset!
    Rbbot::Tools.call("test_echo", {"text" => "1"}, context)
    Rbbot::Tools.call("test_echo", {"text" => "2"}, context)
    expect(a_request(:post, url).with { JSON.parse(it.body)["method"] == "initialize" }).to have_been_made.once
    context.stop
    expect(Rbbot::Tools.call("test_echo", {"text" => "3"}, context)).to eq("Error: Stopped")
    expect(Rbbot::Tools.call("test_write_thing", {}, context)).to eq("The call wasn't made: Stopped.")
  end

  it "cuts a long result, and says so" do
    text = described_class.result_text("content" => [{"type" => "text", "text" => "x" * 70.kilobytes}])
    expect(text.bytesize).to be < 66.kilobytes
    expect(text).to end_with("Ask for less, if the tool can be told to.]")
  end

  it "notes content it can't show" do
    text = described_class.result_text("content" => [
      {"type" => "text", "text" => "see"}, {"type" => "image", "mimeType" => "image/png", "data" => "AAAA"},
      {"type" => "resource_link", "uri" => "res://1", "name" => "One"}, {"type" => "resource", "resource" => {"uri" => "res://2", "text" => "two"}}
    ])
    expect(text).to eq("see\n\n[image: image/png, 3 bytes, which overbee can't show you yet]\n\n[resource: res://1 · One]\n\ntwo")
  end

  it "names the chat's connectors and their tools in the system prompt, as Claude Code names them for a Claude chat" do
    context.environment = {}
    prompt = Rbbot::SystemPrompt.new(context)
    expect(prompt.instructions).to include("## Connectors", "- Test: test_echo, test_write_thing, test_fails, test_structured", "  Use echo to echo.")
    context.claude = true
    expect(Rbbot::SystemPrompt.new(context).instructions).to include("- Test: mcp__rbbot__test_echo,")
    expect(context.tool("test_echo")).to eq("mcp__rbbot__test_echo")
  end
end
