require "rails_helper"
require "tmpdir"
require "pty"

# Runs the real tproj, rbbot-ruby's copy of vendor/tproj, in a PTY as a
# terminal would, against a throwaway home directory and tmux server
RSpec.describe "launching a tproj project" do
  around do |example|
    next skip("there's no rbbot-ruby (OVERBEE_RBBOT_RUBY)") unless RbbotRuby.package
    home = Dir.mktmpdir("overbee-home")
    previous = ENV.to_h.slice("HOME", "TMUX_TMPDIR")
    FileUtils.mkdir_p(["#{home}/.config", "#{home}/work", "#{home}/tmux"])
    File.write("#{home}/.config/tproj.yml", {"sample" => {"abbr" => "smp", "dir" => "#{home}/work", "windows" => 2}}.to_yaml)
    ENV.update("HOME" => home, "TMUX_TMPDIR" => "#{home}/tmux")
    begin
      example.run
    ensure
      Host.new(name: "local").run("tmux", "kill-server")
      ENV.update(previous)
      remove_home(home)
    end
  end

  # kill-server returns before the server and its windows' shells have gone,
  # and they write into the home (the server's socket, shells' history) as
  # they go, which once made removing it fail with ENOTEMPTY
  def remove_home(home)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    sleep 0.05 while Dir.glob("#{home}/tmux/*/*").any? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
    begin
      FileUtils.remove_entry(home)
    rescue Errno::ENOTEMPTY
      raise if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.05
      retry
    end
  end

  let(:host) { Host.new(name: "local") }

  it "reads the project from tproj" do
    expect(host.tproj_project("smp")).to have_attributes(key: "sample", session: "smp", windows: 2, launchable?: true)
  end

  it "builds the session and ends up attached to it" do
    reader, writer, pid = PTY.spawn(Host.child_env, *host.launch_command("smp"), unsetenv_others: true)
    Thread.new {
      begin
        loop { reader.readpartial(65_536) }
      rescue
        nil
      end
    }

    # tproj waits a moment between building windows and attaching
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 8
    sleep 0.1 until host.run("tmux", "list-clients", "-t", "=smp").output.lines.any? ||
        Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

    expect(host.tmux.windows("smp").size).to eq(2)
    expect(host.tmux.sessions.first.path).to eq("#{ENV["HOME"]}/work")
    expect(host.run("tmux", "list-clients", "-t", "=smp").output.lines.size).to eq(1)
  ensure
    Process.kill("HUP", pid) if pid
    writer&.close
    Process.wait(pid) if pid
  end
end
