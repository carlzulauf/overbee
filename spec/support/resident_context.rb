# What resident_spec.rb and spec/lib/rbbot/resident/ share. They start a real
# resident process on this machine, in a directory with no flake or bundle,
# so it's the host's ruby (or rbbot-ruby). Each example's processes are
# ended after it (spec/support/resident_processes.rb). Split across files so
# parallel_rspec can run them at once.
require "tmpdir"
require "pty"

RSpec.shared_context "a resident process" do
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
end
