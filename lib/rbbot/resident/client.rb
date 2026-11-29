# The client of a resident Ruby process (server.rb), which overbee runs on
# the host for each script, with the host's own ruby or rbbot-ruby, not in
# the project's dev shell, so it costs little. It isn't part of overbee,
# and is written for an older ruby too.
#
# Its header, a JSON object, is its argument, and what it carries (the
# script, the prelude of rbbot's extensions, the server's source) comes on
# stdin, by the sizes the header gives. Modes:
#
# - run: runs a script in the process, starting the process first when
#   there's none, which takes a lock so two clients don't both start one.
#   It prints the server's frames, a line of JSON each, ending with the
#   result. The end of stdin, which is how overbee stops a run, stops it.
# - ensure: starts the process if it isn't running.
# - status: every process of this overbee on the host, as one JSON line.
# - shutdown: ends a process.
# - attach: hands this terminal (stdin) to the process for a REPL, and
#   forwards Ctrl-C and resizes until it detaches.
require "json"
require "socket"
require "fileutils"
require "tmpdir"

module ExecuteClient
  # How long a new process has to open its socket: nix develop can take a
  # while the first time
  START_TIMEOUT = 300

  module_function

  def main(header)
    case header.fetch("mode")
    when "run" then run(header, read_payload(header))
    when "ensure" then ensure_process(header, read_payload(header))
    when "status" then status(header)
    when "shutdown" then shutdown(header)
    when "attach" then attach(header)
    else fail!("unknown mode #{header["mode"].inspect}")
    end
  end

  def base(header)
    runtime = ENV["XDG_RUNTIME_DIR"].to_s
    root = (!runtime.empty? && File.directory?(runtime)) ? File.join(runtime, "overbee") : File.join(Dir.tmpdir, "overbee-#{Process.uid}")
    File.join(root, "ruby", header.fetch("instance"))
  end

  # The directory, made private: one that's a link, or someone else's, is
  # refused
  def prepare(dir)
    FileUtils.mkdir_p(dir, mode: 0o700)
    stat = File.lstat(dir)
    fail!("#{dir} isn't a directory of mine") unless stat.directory? && stat.owned?
    File.chmod(0o700, dir) unless (stat.mode & 0o777) == 0o700
  end

  def socket_path(header, name = header.fetch("name"))
    File.join(base(header), "#{name}.sock")
  end

  def emit(frame)
    $stdout.write(JSON.generate(frame), "\n")
    $stdout.flush
  end

  def fail!(message)
    emit("type" => "error", "message" => message)
    exit 1
  end

  # Each part, by its size in bytes. A read of a length comes back as
  # binary, which JSON won't take with anything but ASCII in it, so the
  # parts, which are UTF-8 text, are read as that.
  def read_payload(header)
    sizes = header.fetch("sizes", {})
    %w[source prelude server].each_with_object({}) do |part, payload|
      size = sizes[part].to_i
      payload[part] = ((size > 0) ? $stdin.read(size).to_s : +"").force_encoding(Encoding::UTF_8)
    end
  end

  def connect(path)
    UNIXSocket.new(path)
  rescue SystemCallError
    nil
  end

  # A connection to the process, which is started first when there's none.
  # Returns it, and whether it was started.
  def connection(header, payload)
    path = socket_path(header)
    socket = connect(path)
    return [socket, false] if socket
    dir = File.join(base(header), header.fetch("name"))
    prepare(base(header))
    prepare(dir)
    File.open(File.join(dir, "start.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      lock.flock(File::LOCK_EX)
      socket = connect(path)
      return [socket, false] if socket
      start(header, payload, dir, path)
    end
  end

  def start(header, payload, dir, path)
    fail!("there's no process, and nothing to start one with") if payload["server"].to_s.empty?
    File.write(File.join(dir, "server.rb"), payload["server"])
    File.write(File.join(dir, "prelude.rb"), payload["prelude"])
    config = header.fetch("config", {})
    File.write(File.join(dir, "config.json"), JSON.generate(config))
    gems = Array(config["gems"]).map { |name, requirements| "#{name}\t#{Array(requirements).join(",")}\n" }
    File.write(File.join(dir, "gems.txt"), gems.join)
    FileUtils.rm_f(path)
    log_path = File.join(dir, "log")
    log = File.open(log_path, "a")
    log.puts "[client] starting #{header["name"]} at #{Time.now}"
    log.flush
    env = {"RUBYOPT" => ENV["RUBYOPT"].to_s.split(" ").reject { |option| option.include?("rbbot-ruby") }.join(" ")}
    argv = ["sh", "-c", header.fetch("launch"), "rbbot", header.fetch("directory"), header["fallback"].to_s,
      File.join(dir, "server.rb"), base(header), header.fetch("name")]
    pid = Process.spawn(env, *argv, pgroup: true, in: File::NULL, out: log, err: log, chdir: "/")
    log.close
    wait_for_socket(pid, path, log_path)
  end

  def wait_for_socket(pid, path, log_path)
    deadline = Time.now + START_TIMEOUT
    loop do
      socket = connect(path)
      return [socket, true] if socket
      if Process.waitpid(pid, Process::WNOHANG)
        fail!("The Ruby process didn't start:\n#{tail(log_path)}")
      end
      fail!("The Ruby process didn't open its socket within #{START_TIMEOUT}s:\n#{tail(log_path)}") if Time.now > deadline
      sleep 0.05
    end
  end

  def tail(path, lines = 30)
    File.readlines(path).last(lines).join
  rescue SystemCallError
    ""
  end

  def run(header, payload)
    socket, started = connection(header, payload)
    emit("type" => "started") if started
    message = header.fetch("run").merge("type" => "run", "source" => payload["source"])
    socket.write(JSON.generate(message), "\n")
    Thread.new do
      begin
        $stdin.read
      rescue IOError, SystemCallError
        nil
      end
      begin
        socket.write(JSON.generate("type" => "stop"), "\n")
      rescue IOError, SystemCallError
        nil
      end
    end
    relay(socket)
  end

  # The server's frames, to overbee, until the result
  def relay(socket)
    while (line = socket.gets)
      $stdout.write(line)
      $stdout.flush
      exit 0 if line.start_with?('{"type":"result"')
    end
    fail!("The Ruby process ended while the script ran (exit!, or a crash), so its state is gone. The next script starts a fresh one.")
  end

  def ensure_process(header, payload)
    socket, started = connection(header, payload)
    socket.close
    emit("type" => "ready", "started" => started, "process" => request(socket_path(header), {"type" => "status"}))
  end

  # Each process of this overbee here, as its status, and the files of any
  # that's gone, removed
  def status(header)
    dir = base(header)
    processes = Dir.glob(File.join(dir, "*.sock")).sort.filter_map do |path|
      name = File.basename(path, ".sock")
      reply = request(path, {"type" => "status"})
      next reply.merge("name" => name) if reply
      remove(dir, name)
      nil
    end
    emit("type" => "processes", "processes" => processes)
  end

  def request(path, message, timeout: 3)
    socket = connect(path) or return
    socket.write(JSON.generate(message), "\n")
    return unless socket.wait_readable(timeout)
    line = socket.gets
    line && JSON.parse(line)
  rescue IOError, SystemCallError, JSON::ParserError
    nil
  ensure
    socket&.close
  end

  def remove(dir, name)
    FileUtils.rm_f([File.join(dir, "#{name}.sock"), File.join(dir, "#{name}.json")])
  end

  # By its socket, or by its pid when it doesn't answer
  def shutdown(header)
    dir = base(header)
    name = header.fetch("name")
    reply = request(socket_path(header), {"type" => "shutdown"})
    unless reply
      info = begin
        JSON.parse(File.read(File.join(dir, "#{name}.json")))
      rescue SystemCallError, JSON::ParserError
        {}
      end
      begin
        Process.kill("TERM", info["pid"].to_i) if info["pid"].to_i > 0
      rescue SystemCallError
        nil
      end
      remove(dir, name)
    end
    emit("type" => reply ? "ok" : "gone")
  end

  # Hands the terminal to the process, then passes on Ctrl-C and resizes
  # until the REPL's done
  def attach(header)
    socket = connect(socket_path(header))
    unless socket
      warn "There's no Ruby process for #{header["name"]} any more."
      exit 1
    end
    # TERM is this terminal's, which the process may not have: one started
    # over SSH without a terminal has TERM=dumb, or none
    socket.write(JSON.generate("type" => "attach", "term" => ENV["TERM"]), "\n")
    # The terminal goes once the process asks, so none of its byte is read
    # with the request
    reply = JSON.parse(socket.gets.to_s.strip.then { |line| line.empty? ? "{}" : line })
    unless reply["type"] == "send_terminal"
      warn reply["message"] || "The Ruby process didn't take the terminal."
      exit 1
    end
    socket.send_io($stdin)
    lock = Mutex.new
    send = lambda do |type|
      Thread.new do
        lock.synchronize { socket.write(JSON.generate("type" => type), "\n") }
      rescue IOError, SystemCallError
        nil
      end
    end
    trap("INT") { send.call("interrupt") }
    trap("WINCH") { send.call("winch") }
    trap("HUP") { exit 0 }
    while (line = socket.gets)
      frame = JSON.parse(line)
      case frame["type"]
      when "error"
        warn frame["message"]
        exit 1
      when "detached" then exit 0
      end
    end
    warn "\r\nThe Ruby process ended."
    exit 0
  end
end

ExecuteClient.main(JSON.parse(ARGV.fetch(0))) if $PROGRAM_NAME == "-e" || $PROGRAM_NAME == __FILE__
