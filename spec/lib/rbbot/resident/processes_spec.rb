require "rails_helper"
require "support/resident_context"

# Resident processes' lives, and their REPLs (see spec/support/resident_context.rb)
RSpec.describe Rbbot::Resident do
  include_context "a resident process"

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

  # As it is when there's no Pry, as there isn't with the specs' extensions.
  # A garbage collection mid-session once closed the terminal under IRB.
  it "runs IRB on the REPL's terminal when there's no Pry" do
    run(%(Gem.paths = {"GEM_PATH" => Gem.default_dir}\n$LOAD_PATH.reject! { it.include?("/pry-") }\n1))
    output = repl("6 * 7") { run("GC.start\n1") }.gsub(/\e\[[\d;?]*[A-Za-z]/, "")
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
