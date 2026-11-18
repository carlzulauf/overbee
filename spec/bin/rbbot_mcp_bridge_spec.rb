require "rails_helper"

# The bridge as Claude Code runs it: a plain ruby process, with no bundle
RSpec.describe "bin/rbbot-mcp-bridge" do
  let(:root) { Dir.mktmpdir("bridge") }
  let(:path) { File.join(root, "test.sock") }
  let(:listener) { UNIXServer.new(path) }

  after { FileUtils.rm_rf(root) }

  def bridge(socket_path)
    Bundler.with_unbundled_env { Open3.popen3(RbConfig.ruby, Rails.root.join("bin/rbbot-mcp-bridge").to_s, socket_path) }
  end

  def within(&) = Timeout.timeout(5, &)

  it "passes lines both ways, and exits when the socket closes" do
    listener
    stdin, stdout, stderr, process = bridge(path)
    server = within { listener.accept }

    stdin.write(%({"id":1}\n))
    expect(within { server.gets }).to eq(%({"id":1}\n))
    server.write(%({"id":1,"result":{}}\n))
    expect(within { stdout.gets }).to eq(%({"id":1,"result":{}}\n))

    server.close
    expect(within { process.value }).to be_success
    expect(stderr.read).to eq("")
  ensure
    [stdin, stdout, stderr].compact.each(&:close)
  end

  it "exits when Claude Code closes its stdin" do
    listener
    stdin, stdout, stderr, process = bridge(path)
    server = within { listener.accept }
    stdin.close
    expect(within { process.value }).to be_success
    expect(within { server.gets }).to be_nil
  ensure
    [stdout, stderr].compact.each(&:close)
    server&.close
  end

  it "fails, saying why, when it can't connect" do
    stdin, stdout, stderr, process = bridge(path)
    expect(within { process.value }).not_to be_success
    expect(stderr.read).to start_with("rbbot-mcp-bridge: can't connect to #{path}")
  ensure
    [stdin, stdout, stderr].compact.each(&:close)
  end

  it "reaches an Rbbot::McpServer" do
    context = Rbbot::Context.new(host: hosts(:local), directory: root)
    server = Rbbot::McpServer.new(context, call: ->(name, *) { "called #{name}" }, directory: File.join(root, "overbee")).start
    stdin, stdout, stderr, process = bridge(server.path)

    stdin.write(%({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"execute_ruby"}}\n))
    expect(JSON.parse(within { stdout.gets })["result"]).to eq("content" => [{"type" => "text", "text" => "called execute_ruby"}], "isError" => false)

    server.close
    expect(within { process.value }).to be_success
  ensure
    [stdin, stdout, stderr].compact.each(&:close)
    server&.close
  end
end
