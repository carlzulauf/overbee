require "rails_helper"
require "tmpdir"

# Against a real tmux server, in a throwaway socket directory
RSpec.describe Tmux do
  around do |example|
    Dir.mktmpdir("overbee-tmux") do |dir|
      previous = ENV["TMUX_TMPDIR"]
      ENV["TMUX_TMPDIR"] = dir
      begin
        example.run
      ensure
        Host.new(name: "local").run("tmux", "kill-server")
        ENV["TMUX_TMPDIR"] = previous
      end
    end
  end

  let(:tmux) { Host.new(name: "local").tmux }

  it "is empty when no server is running" do
    expect(tmux.sessions).to eq([])
  end

  it "creates, lists and kills sessions" do
    expect(tmux.create("alpha", directory: "/tmp")).to be(true)
    expect(tmux.sessions.map(&:name)).to eq(["alpha"])
    expect(tmux.sessions.first.path).to eq("/tmp")
    expect(tmux.exists?("alpha")).to be(true)
    expect(tmux.kill("alpha")).to be(true)
    expect(tmux.exists?("alpha")).to be(false)
  end

  it "matches session names exactly" do
    tmux.create("alphabet")
    expect(tmux.exists?("alpha")).to be(false)
    expect(tmux.kill("alpha")).to be(false)
    expect(tmux.exists?("alphabet")).to be(true)
  end

  it "lists windows and selects them" do
    tmux.create("win")
    Host.new(name: "local").run("tmux", "new-window", "-d", "-t", "=win:", "-n", "second")
    windows = tmux.windows("win")
    expect(windows.map(&:name)).to include("second")
    second = windows.detect { |window| window.name == "second" }
    tmux.select_window("win", second.index)
    expect(tmux.windows("win").detect(&:active).name).to eq("second")
  end

  it "reads what Claude or pi in each window is doing, the most urgent of the two" do
    tmux.create("agents")
    host = Host.new(name: "local")
    %w[claude pi both].each { |name| host.run("tmux", "new-window", "-d", "-t", "=agents:", "-n", name) }
    set = ->(window, option, state) { host.run("tmux", "set-option", "-w", "-t", "=agents:#{window}", option, state) }
    set.call("claude", "@claude", "busy")
    set.call("pi", "@pi", "idle")
    set.call("both", "@claude", "idle")
    set.call("both", "@pi", "waiting")

    agents = tmux.windows("agents").to_h { |window| [window.name, window.agent] }
    expect(agents.values_at("claude", "pi", "both")).to eq(%w[busy idle waiting])
    expect(agents.except("claude", "pi", "both").values).to all(be_nil)
  end

  it "picks the most urgent agent state" do
    expect(Tmux.agent_state("idle", "busy")).to eq("busy")
    expect(Tmux.agent_state("", nil)).to be_nil
    expect(Tmux.agent_state("bogus", "idle")).to eq("idle")
  end

  it "scrolls with copy mode and captures the pane" do
    tmux.create("cap")
    host = Host.new(name: "local")
    host.run("tmux", "send-keys", "-t", "=cap:", "seq 1 200", "Enter")
    # the login shell can take a while to start, so wait for seq to finish
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
    sleep 0.3 until tmux.capture("cap").to_s.match?(/^200$/) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    expect(tmux.capture("cap")).to include("150")
    tmux.scroll("cap", 5)
    expect(host.run("tmux", "display-message", "-p", "-t", "=cap:", "\#{pane_in_mode}").output.strip).to eq("1")
  end
end
