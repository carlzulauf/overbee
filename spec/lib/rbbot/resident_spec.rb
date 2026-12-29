require "rails_helper"
require "tmpdir"
require "pty"

# These start a real resident process on this machine, in a directory with
# no flake or bundle, so it's the host's ruby (or rbbot-ruby). Each example's
# processes are ended after it (spec/support/resident_processes.rb).
RSpec.describe Rbbot::Resident do
  let(:host) { hosts(:local) }
  let(:directory) { Dir.mktmpdir("resident") }
  let(:name) { "chat-9001" }

  after { FileUtils.remove_entry(directory) }

  def run(source, timeout: 30, &block)
    described_class.start(host, directory, source, name:, run: {id: SecureRandom.hex(4)}, timeout:, &block).wait
  end

  # Attaches a REPL from a terminal, types line once there's a prompt
  # (Pry's or IRB's, as what's typed before it is dropped), and detaches,
  # returning what the terminal showed
  def repl(line)
    prompt = /\)(?::\d+)?> / # pry(main)> or irb(main):001>
    output = +""
    PTY.spawn({"TERM" => "xterm-256color"}, *described_class.attach_command(host, name)) do |reader, writer, pid|
      Timeout.timeout(30) do
        output << reader.readpartial(4096) until output.match?(prompt)
        writer.write("#{line}\r")
        output << reader.readpartial(4096) until output.scan(prompt).size > 1
        writer.write("exit\r")
        loop { output << reader.readpartial(4096) }
      rescue EOFError, Errno::EIO
        nil
      end
      Process.wait(pid)
    end
    output
  end

  it "keeps what a script defines for the next, and returns its last value" do
    first = run(%(count = 41\n@seen = [1]\n$total = 2\ndef double(x) = x * 2\nclass Thing; end\ncount + 1))
    expect(first).to have_attributes(status: :ran, exit_status: 0, value: "42", started: true)
    expect(first.definitions).to eq("locals" => ["count"], "ivars" => ["@seen"], "globals" => ["$total"],
      "constants" => ["Thing"], "methods" => ["double"])

    second = run(%(puts double(count)\n@seen << 2\n[@seen, $total, Thing.name]))
    expect(second).to have_attributes(stdout: "82\n", value: %([[1, 2], 2, "Thing"]), started: false)
    expect(second.process).to include("pid" => first.process["pid"], "scripts" => 2)
  end

  it "runs in the directory, with output from Ruby and child processes in the order it was written" do
    chunks = []
    result = run(%(puts Dir.pwd\nsystem("echo", "child")\nwarn "oops"\nputs "after"\nnil)) { |stream, text| chunks << [stream, text] }
    expect(result.stdout).to eq("#{File.realpath(directory)}\nchild\nafter\n")
    expect(result.stderr).to eq("oops\n")
    expect(result.value).to be_nil
    expect(chunks.map(&:first)).to include(:stdout, :stderr)
  end

  it "runs a script with more than ASCII in it" do
    result = run(%(# Say "…"\nputs "⋮ café"\n"…"))
    expect(result).to have_attributes(status: :ran, exit_status: 0, stdout: "⋮ café\n", value: %("…"))
  end

  it "takes exit and abort as the exit status, without ending the process" do
    expect(run("exit 3")).to have_attributes(status: :ran, exit_status: 3)
    expect(run(%(abort "no"))).to have_attributes(exit_status: 1, stderr: "no\n")
    expect(run("1")).to have_attributes(exit_status: 0, started: false)
  end

  it "reports an exception with the script's own lines" do
    result = run(%(def boom = raise(ArgumentError, "bad")\n\nboom))
    expect(result.exit_status).to eq(1)
    expect(result.stderr).to match(%r{\A.*/scripts/\w+\.rb:1:in 'Object#boom': bad \(ArgumentError\)\n\tfrom .*\.rb:3:in '<main>'\n\z})
    expect(result.stderr).not_to include("server.rb")
  end

  it "refuses what would change every script's process, saying what to do instead" do
    expect(run(%(Dir.chdir("/tmp"))).stderr).to include("Dir.chdir isn't allowed here", "chdir:")
    expect(run("fork { }").stderr).to include("fork isn't allowed here")
    expect(run(%(exec "true")).stderr).to include("exec isn't allowed here")
    expect(run(%(trap("INT") { }))).to have_attributes(exit_status: 1, stderr: include("Signal.trap isn't allowed here"))
    expect(run(%(ENV["RBBOT_TEST"] = "1"\nputs ENV["RBBOT_TEST"])).stderr).to include("ENV is shared by every script")
  end

  it "lets a script capture its own $stdout without taking every script's" do
    result = run(%(require "stringio"\nold = $stdout\n$stdout = StringIO.new\nputs "hidden"\ncaptured = $stdout.string\n$stdout = old\nputs captured.upcase))
    expect(result.stdout).to eq("HIDDEN\n")
  end

  it "stops a script, killing its child processes" do
    started = Time.now
    handle = described_class.start(host, directory, %(system("sleep", "30")), name:, run: {id: "slow"})
    sleep 1
    handle.stop
    expect(handle.wait).to have_attributes(status: :stopped)
    expect(Time.now - started).to be < 10
    expect(run("1").value).to eq("1")
  end

  it "times a script out" do
    expect(run("sleep 30", timeout: 1)).to have_attributes(status: :timed_out, exit_status: 130)
  end

  it "runs scripts in parallel, sharing their state" do
    run("@hits = Queue.new")
    handles = 3.times.map do |index|
      described_class.start(host, directory, %(sleep 1\n@hits << #{index}), name:, run: {id: "p#{index}"})
    end
    started = Time.now
    results = handles.map(&:wait)
    expect(Time.now - started).to be < 2.5
    expect(results.map(&:status)).to all(eq(:ran))
    expect(run("@hits.size").value).to eq("3")
  end

  it "passes on what a script's threads wrote after it ended, with the next script's output" do
    run(%(Thread.new { sleep 0.3; puts "late" }\nputs "early"\nnil))
    sleep 1
    expect(run("puts 'next'\nnil").stdout).to match(/\A\[output from run \w+'s threads, after it ended\]\nlate\n\[end of run \w+'s output\]\nnext\n\z/)
  end

  it "has Execute, for what scripts share" do
    expect(run(%(Execute.once(:answer) { sleep 0.2; 42 } + Execute.once(:answer) { 0 })).value).to eq("84")
    expect(run(%(Execute.shared[:hits] = 0\n3.times.map { Thread.new { Execute.lock(:hits) { Execute.shared[:hits] += 1 } } }.each(&:join)\nExecute.shared[:hits])).value).to eq("3")
    expect(run(%(@big = "x" * 100\nbig = 1\nExecute.forget(:@big)\nExecute.forget(:big)\n[defined?(@big), big])).value).to eq("[nil, nil]")
    expect(run(%(Execute.runs.first.source)).value).to eq(%("Execute.runs.first.source"))
    # The run before last made big, and forgot @big as soon as it made it
    expect(run(%(Execute.changes(Execute.runs[2].id))).value).to eq(%({"locals" => ["big"]}))
    expect(run(%(Execute.memory > 0 && Execute.started_at.is_a?(Time) && Execute.idle_for >= 0)).value).to eq("true")
  end

  it "says a directory isn't a Rails app when asked to boot one" do
    result = run("Execute.init_rails")
    expect(result.stderr).to include("There's no config/environment.rb in", "(Execute::NotRails)")
  end

  it "ends the process once a script that asks has returned" do
    expect(run("Execute.restart").value).to include("The process ends once this script returns")
    sleep 0.5
    expect(run("1").started).to be(true)
  end

  it "ends an idle process, unless a script preserved it" do
    stub_const("Rbbot::Resident::IDLE_TIMEOUT", 1.second)
    expect(run("Execute.preserved?").value).to eq("false")
    expect(described_class.start(host, directory, "Execute.preserve!", name: "chat-9002", run: {id: "keep"}).wait.value)
      .to include("won't end itself")
    # A 1s limit is checked every quarter second
    names = Timeout.timeout(10) do
      loop do
        names = described_class.processes(host).pluck("name")
        break names if names == ["chat-9002"]
        sleep 0.1
      end
    end
    expect(names).to eq(["chat-9002"])
  end

  it "lists the processes, and ends one" do
    run("1")
    processes = described_class.processes(host)
    expect(processes).to contain_exactly(include("name" => name, "scripts" => 1, "memory" => be > 0))
    expect(described_class.shutdown(host, name)).to be(true)
    expect(described_class.processes(host)).to eq([])
    expect(run("1").started).to be(true)
  end

  it "says when the process ends while a script runs" do
    result = run("exit!")
    expect(result.status).to eq(:failed)
    expect(result.stderr).to include("The Ruby process ended while the script ran")
    expect(run("1").started).to be(true)
  end

  it "starts a process for a REPL, saying how it is, with rbbot's gems installed first" do
    allow(Rbbot::Extensions).to receive(:install_missing)
    ready = described_class.ensure_running(host, directory, name:)
    expect(ready).to include("type" => "ready", "started" => true, "process" => include("name" => name, "scripts" => 0))
    expect(described_class.ensure_running(host, directory, name:)).to include("started" => false)
    expect(Rbbot::Extensions).to have_received(:install_missing).with(host, directory).once
  end

  # As a process started over SSH, without a terminal, is: TERM=dumb, and
  # Reline loaded with it
  it "gives a REPL the terminal's line editing in a process with TERM=dumb" do
    run(%(ENV["TERM"] = "dumb"\nrequire "reline"\nReline::IOGate.dumb?)).then { expect(it.value).to eq("true") }
    output = repl(%(puts [ENV["TERM"], Reline::IOGate.class].join(" ")))
    expect(output).to include("xterm-256color Reline::ANSI")
  end

  # As it is when there's no Pry, as there isn't with the specs' extensions
  it "runs IRB on the REPL's terminal when there's no Pry" do
    run(%(Gem.paths = {"GEM_PATH" => Gem.default_dir}\n$LOAD_PATH.reject! { it.include?("/pry-") }\n1))
    output = repl("6 * 7").gsub(/\e\[[\d;?]*[A-Za-z]/, "")
    expect(output).to include("so it's IRB").and include("irb(main):001> 6 * 7").and include("=> 42")
  end

  it "keeps another overbee's processes apart, by its database" do
    expect(described_class.instance).to match(/\A\h{12}\z/)
    expect(described_class.local_directory).to end_with("/ruby/#{described_class.instance}")
  end

  it "tells a chat's scripts, and what they run, which chat they're for, and on which overbee" do
    chat = hosts(:local).projects.create!(key: "app", directory: directory).chats.create!(id: 9001)
    source = %(ENV.values_at("OVERBEE_CHAT_ID", "OVERBEE_INSTANCE").join(" ") + " " + IO.popen(["printenv", "OVERBEE_CHAT_ID"], &:read).strip)
    result = described_class.start(host, directory, source, name:, chat:, run: {id: "env"}).wait
    expect(result.value).to eq(%("9001 #{described_class.instance} 9001"))
  end
end
