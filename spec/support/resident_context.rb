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

  # Attaches a REPL from a terminal, types line once its prompt has settled
  # (what's typed before the prompt is dropped), waits for the line's
  # result and the next prompt, and detaches, returning what the terminal
  # showed. A busy machine can draw the first prompt twice, as
  # "irb(main):001> irb(main):001> ", so a second prompt isn't the result:
  # the next prompt is the one on a line after the typed one. A block runs
  # just before typing, with the REPL attached.
  def repl(line)
    prompt = /\)(?::\d+)?> / # pry(main)> or irb(main):001>
    escape = /\e\[[\d;?]*[A-Za-z]/
    output = +""
    PTY.spawn({"TERM" => "xterm-256color"}, *described_class.attach_command(host, name)) do |reader, writer, pid|
      Timeout.timeout(30) do
        output << reader.readpartial(4096) until output.match?(prompt)
        output << reader.readpartial(4096) while reader.wait_readable(0.3)
        yield if block_given?
        typed_at = output.size
        writer.write("#{line}\r")
        output << reader.readpartial(4096) until output[typed_at..].gsub(escape, "").match?(/\n.*#{prompt}/m)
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
