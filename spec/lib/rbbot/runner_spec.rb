require "rails_helper"
require "tmpdir"

# These run real scripts with this machine's ruby
RSpec.describe Rbbot::Runner do
  let(:host) { hosts(:local) }
  let(:runner) { described_class.new(host, Dir.home) }

  it "runs a script in the directory, returning its output and exit status" do
    result = runner.run(%(puts Dir.pwd\nwarn "oops"\nexit 3\n))
    expect(result.stdout).to eq("#{Dir.home}\n")
    expect(result.stderr).to eq("oops\n")
    expect(result.exit_status).to eq(3)
    expect(result.status).to eq(:ran)
    expect(result.duration).to be > 0
  end

  it "keeps overbee's environment out" do
    stub_const("ENV", ENV.to_h.merge("RAILS_MASTER_KEY" => "secret"))
    expect(runner.run(%(puts ENV.key?("RAILS_MASTER_KEY"))).stdout).to eq("false\n")
  end

  it "streams output as it comes" do
    chunks = []
    runner.run(%($stdout.sync = true\nputs 1\nwarn 2\n)) { |stream, text| chunks << [stream, text] }
    expect(chunks).to contain_exactly([:stdout, "1\n"], [:stderr, "2\n"])
  end

  it "gives output as UTF-8, with ␀ for a NUL, which SQLite would end the SQL at" do
    chunks = []
    result = runner.run(%($stdout.write "a\\0b\\xFFc\\n")) { |_stream, text| chunks << text }
    expect(result.stdout).to eq("a␀b\uFFFDc\n")
    expect(result.stdout.encoding).to eq(Encoding::UTF_8)
    expect(chunks.join).to eq("a␀b\uFFFDc\n")
  end

  it "reads data after __END__" do
    expect(runner.run(%(puts DATA.read\n__END__\nhello\n)).stdout).to eq("hello\n")
  end

  it "requires a prelude before the script, leaving its line numbers alone" do
    result = runner.run(%(puts greeting\nputs __LINE__\n), prelude: %(def greeting = "hi"\n))
    expect(result.stdout).to eq("hi\n2\n")
  end

  it "kills a script at its timeout, with the processes it started" do
    result = described_class.new(host, Dir.home, timeout: 0.5).run(%(puts 1\n$stdout.flush\nsystem("sleep", "30")\n))
    expect(result.status).to eq(:timed_out)
    expect(result.stdout).to eq("1\n")
    expect(result.duration).to be < 5
  end

  it "stops a run from another thread" do
    run = runner.start(%(sleep 30))
    Thread.new {
      sleep 0.3
      run.stop
    }
    result = run.wait
    expect(result.status).to eq(:stopped)
    expect(result.duration).to be < 5
  end

  it "says when the directory isn't there" do
    result = described_class.new(host, "/nonexistent/rbbot").run("puts 1")
    expect(result.exit_status).not_to eq(0)
    expect(result.stderr).to include("/nonexistent/rbbot")
  end

  it "runs over SSH with the script's directory and rbbot-ruby as arguments" do
    allow(RbbotRuby).to receive(:on).and_return("/nix/store/abc-rbbot-ruby")
    command = described_class.new(hosts(:remote), "/home/carl/my project").command
    expect(command.first(1) + command.last(2)).to eq(["ssh", "--", command.last])
    expect(Shellwords.split(command.last)).to eq(["sh", "-c", described_class::LAUNCH, "rbbot", "/home/carl/my project",
      "/nix/store/abc-rbbot-ruby", "-e", described_class::WRAPPER])
  end

  # LAUNCH alone, with stand-ins for ruby, nix and git that say which they
  # are: nix runs --command's argv with the dev shell's bin first, as
  # nix develop does
  describe "choosing the ruby" do
    around do |example|
      Dir.mktmpdir("rbbot-launch") do |dir|
        @dir = dir
        example.run
      end
    end

    def stand_in(path, body)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "#!/bin/sh\n#{body}\n")
      File.chmod(0o755, path)
    end

    def launch(project, host_ruby: true, shell_ruby: false, fallback: true, git_root: nil, tracked: true, direnv: nil)
      FileUtils.mkdir_p(project)
      FileUtils.rm_f("#{@dir}/tools/direnv")
      # direnv's own status line, 0 being allowed, and exec with the
      # .envrc's bin first
      if direnv
        stand_in("#{@dir}/tools/direnv", <<~SH)
          case "$1" in
            status) echo "Found RC allowed #{(direnv == :allowed) ? 0 : 1}";;
            exec) shift 2; PATH="#{@dir}/envrc:$PATH" exec "$@";;
          esac
        SH
      end
      stand_in("#{@dir}/tools/nix", %(while [ "$1" != --command ]; do shift; done; shift; PATH="#{@dir}/shell:$PATH" exec "$@"))
      stand_in("#{@dir}/tools/git", if git_root
        %{case "$*" in *ls-files*) exit #{tracked ? 0 : 1};; esac; echo #{git_root}}
      else
        "exit 128"
      end)
      FileUtils.rm_rf(%W[#{@dir}/host #{@dir}/shell #{@dir}/envrc #{@dir}/fallback])
      stand_in("#{@dir}/envrc/ruby", "echo envrc") if direnv
      stand_in("#{@dir}/host/ruby", "echo host") if host_ruby
      stand_in("#{@dir}/shell/ruby", "echo devshell") if shell_ruby
      stand_in("#{@dir}/fallback/bin/ruby", "echo fallback") if fallback
      # sh alone, without the rest of /bin, which has a ruby on some systems
      FileUtils.mkdir_p("#{@dir}/system")
      FileUtils.ln_sf("/bin/sh", "#{@dir}/system/sh")
      path = ["#{@dir}/tools", ("#{@dir}/host" if host_ruby), "#{@dir}/system"].compact.join(":")
      output, status = Open3.capture2e({"PATH" => path}, "/bin/sh", "-c", described_class::LAUNCH, "rbbot", project,
        fallback ? "#{@dir}/fallback" : "", "-e", "", unsetenv_others: true)
      [output.strip, status.exitstatus]
    end

    it "is the host's without a flake, or rbbot-ruby when the host has none" do
      expect(launch("#{@dir}/plain")).to eq(["host", 0])
      expect(launch("#{@dir}/plain", host_ruby: false)).to eq(["fallback", 0])
      expect(launch("#{@dir}/plain", host_ruby: false, fallback: false)).to eq(["rbbot: there is no ruby here", 127])
    end

    it "is the dev shell's in a project with a flake, or rbbot-ruby when the dev shell has none" do
      FileUtils.mkdir_p("#{@dir}/flaked")
      FileUtils.touch("#{@dir}/flaked/flake.nix")
      expect(launch("#{@dir}/flaked", shell_ruby: true)).to eq(["devshell", 0])
      expect(launch("#{@dir}/flaked")).to eq(["fallback", 0])
      expect(launch("#{@dir}/flaked", fallback: false)).to eq(["host", 0])
    end

    it "finds the flake at the git root when the project's directory has none" do
      FileUtils.mkdir_p("#{@dir}/repo/app")
      FileUtils.touch("#{@dir}/repo/flake.nix")
      expect(launch("#{@dir}/repo/app", shell_ruby: true, git_root: "#{@dir}/repo")).to eq(["devshell", 0])
      expect(launch("#{@dir}/repo/app", shell_ruby: true)).to eq(["host", 0])
    end

    it "leaves out a flake git doesn't track yet, which nix won't read" do
      FileUtils.mkdir_p("#{@dir}/repo")
      FileUtils.touch("#{@dir}/repo/flake.nix")
      expect(launch("#{@dir}/repo", shell_ruby: true, git_root: "#{@dir}/repo", tracked: false)).to eq(["host", 0])
    end

    it "is the .envrc's when direnv has allowed one, before a flake" do
      FileUtils.mkdir_p("#{@dir}/repo")
      FileUtils.touch("#{@dir}/repo/flake.nix")
      expect(launch("#{@dir}/repo", shell_ruby: true, git_root: "#{@dir}/repo", direnv: :allowed)).to eq(["envrc", 0])
      expect(launch("#{@dir}/plain", direnv: :allowed)).to eq(["envrc", 0])
    end

    it "leaves out an .envrc direnv hasn't allowed" do
      FileUtils.mkdir_p("#{@dir}/repo")
      FileUtils.touch("#{@dir}/repo/flake.nix")
      expect(launch("#{@dir}/repo", shell_ruby: true, git_root: "#{@dir}/repo", direnv: :blocked)).to eq(["devshell", 0])
      expect(launch("#{@dir}/plain", direnv: :blocked)).to eq(["host", 0])
    end
  end
end
