require "rails_helper"
require "open3"

RSpec.describe Editor do
  let(:dir) { Dir.mktmpdir("editor") }
  # Unique, so the start's pkill can only ever find this spec's servers
  let(:name) { "spec#{SecureRandom.hex(3)}" }
  # Stands in for openvscode-server: answers HTTP where it's told, until killed
  let(:package) do
    File.join(dir, "pkg").tap do |package|
      FileUtils.mkdir_p("#{package}/bin")
      File.write("#{package}/bin/openvscode-server", <<~RUBY)
        #!#{RbConfig.ruby}
        require "socket"
        socket = ARGV[ARGV.index("--socket-path") + 1]
        File.write("\#{socket}.args", ARGV.join("\n"))
        server = UNIXServer.new(socket)
        loop do
          client = server.accept
          client.readpartial(1024)
          client.write("HTTP/1.0 404 Not Found\r\n\r\n")
        rescue EOFError, SystemCallError
          nil
        ensure
          client&.close
        end
      RUBY
      File.chmod(0o755, "#{package}/bin/openvscode-server")
    end
  end

  before do
    stub_const("ENV", ENV.to_h.merge("OVERBEE_EDITOR" => package, "XDG_RUNTIME_DIR" => dir))
  end

  after do
    system("pkill", "-f", "--", "--socket-path [^ ]*/editor-#{name}-")
    FileUtils.rm_rf(dir)
  end

  it "is reached under its host's path, opening the folder it's given" do
    editor = Editor.new(Host.new(name: "nax"))
    expect(editor.url("/src/my app")).to eq("/editors/nax/?folder=%2Fsrc%2Fmy+app")
    expect(editor.server_command("/s.sock")).to include("--socket-path", "/s.sock", "--server-base-path", "/editors/nax", "--without-connection-token")
  end

  it "stops itself once idle, a day after a window's lost its connection" do
    options = Editor.new(Host.new(name: "nax")).server_options
    expect(options).to include("--enable-remote-auto-shutdown")
    expect(options.each_cons(2)).to include(["--reconnection-grace-time", "86400"])
  end

  it "names its socket for the host, the package and the options, in a private directory" do
    socket = Editor.new(Host.new(name: "nax")).socket_path
    expect(socket).to match(%r{\A#{dir}/overbee/editor-nax-\h{8}\.sock\z})
    expect(File.stat(File.join(dir, "overbee")).mode & 0o777).to eq(0o700)

    stub_const("Editor::GRACE", 1.hour)
    expect(Editor.new(Host.new(name: "nax")).socket_path).not_to eq(socket)
  end

  it "tunnels to an SSH host's socket on a connection of its own" do
    editor = Editor.new(Host.new(name: "nax", ssh: "carl@nax"))
    command = editor.tunnel_command("/run/user/1000/overbee/x.sock")
    expect(command).to include("-N", "ControlPath=none", "ExitOnForwardFailure=yes", "#{editor.socket_path}:/run/user/1000/overbee/x.sock")
    expect(command.last).to eq("carl@nax")
  end

  describe "starting on an SSH host" do
    # The script as the host runs it, here, with a home of its own
    def run_remote_start(editor)
      env = { "HOME" => dir, "XDG_RUNTIME_DIR" => File.join(dir, "remote") }
      FileUtils.mkdir_p(env["XDG_RUNTIME_DIR"])
      output, = Open3.capture2(env, *editor.remote_start_command)
      output.strip
    end

    it "starts the server, and finds it running the next time" do
      editor = Editor.new(Host.new(name: name, ssh: "carl@nax"))
      socket = File.join(dir, "remote", "overbee", editor.socket_name)

      expect(run_remote_start(editor)).to eq("socket #{socket}")
      expect { UNIXSocket.new(socket).close }.not_to raise_error
      expect(File.read("#{socket}.args").split("\n")).to eq(["--socket-path", socket, *editor.server_options])
      server = `pgrep -f -- "--socket-path #{socket}"`.split

      expect(run_remote_start(editor)).to eq("socket #{socket}")
      expect(`pgrep -f -- "--socket-path #{socket}"`.split).to eq(server)
    end

    it "says when the package can't be had" do
      stub_const("ENV", ENV.to_h.merge("OVERBEE_EDITOR" => "#{dir}/missing"))
      editor = Editor.new(Host.new(name: name, ssh: "carl@nax"))
      expect(run_remote_start(editor)).to match(/\Aerror nix (isn't installed there|couldn't fetch)/)
    end
  end

  describe "#running?" do
    it "isn't, when the socket only accepts, as a tunnel to a server that's gone does" do
      editor = Editor.new(Host.new(name: name, ssh: "carl@nax"))
      listener = UNIXServer.new(editor.socket_path)
      closer = Thread.new { loop { listener.accept.close } }
      expect(editor.running?).to be(false)
      expect(editor.connect(check: true)).to be_nil
      expect(editor.connect).to be_a(UNIXSocket)
    ensure
      closer&.kill
      listener&.close
    end

    it "isn't, with no socket at all" do
      expect(Editor.new(Host.new(name: name)).running?).to be(false)
    end
  end

  describe "#status" do
    it "starts the server on this machine in the background, and is ready once it answers" do
      editor = Editor.new(Host.new(name: name))
      expect(editor.status).to eq(state: "starting")
      Editor.starts[name].join(10)
      expect(editor.status).to eq(state: "ready")
      expect(editor.connect).to be_a(UNIXSocket)
    end

    it "reports a failed start once, and tries again after" do
      editor = Editor.new(Host.new(name: name, ssh: "carl@nax"))
      allow(editor.host).to receive(:run).and_return(Host::Result.new("error nix isn't installed there\n", true))
      expect(editor.status).to eq(state: "starting")
      Editor.starts[name].join(10)
      expect(editor.status).to eq(state: "failed", error: "nix isn't installed there")
      expect(editor.status).to eq(state: "starting")
    end
  end
end
