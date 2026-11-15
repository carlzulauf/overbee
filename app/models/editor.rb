require "socket"

# openvscode-server on a host, which overbee proxies under /editors/<host>.
#
# There's one server per host, opening whichever folder its URL names. It
# listens on a socket in a private directory, which overbee connects to. On
# this machine that's the server's own socket; for an SSH host, it's the near
# end of an `ssh -L` tunnel to the server's socket over there. The server is
# the nix store path overbee was built with (OVERBEE_EDITOR), which an SSH
# host fetches from the binary cache the first time, so it only needs nix.
#
# Servers outlive overbee, so a restart finds them running. Starting takes a
# while, the first fetch on an SSH host most of all, so it happens in a
# thread that the editor page polls.
class Editor
  # The first fetch of the package over a slow link
  START_TIMEOUT = 300
  # Servers and tunnels are up in about a second once the package is there
  READY_TIMEOUT = 15
  SSH_TUNNEL_OPTIONS = %w(
    -N -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=15 -o ServerAliveCountMax=3
    -o ControlMaster=no -o ControlPath=none -o ExitOnForwardFailure=yes -o StreamLocalBindUnlink=yes
  )

  # Run on an SSH host as sh -c, with the package, socket name, base path and
  # host name as $1 to $4. Errors are printed rather than exited with, as
  # Host#run doesn't read stderr. On one line, as any login shell passes it on.
  REMOTE_START = <<~SH.squish
    dir="${XDG_RUNTIME_DIR:-$HOME/.cache}/overbee"; mkdir -p "$dir" "$HOME/.cache/overbee" && chmod 700 "$dir" || exit 1;
    sock="$dir/$2";
    if [ -S "$sock" ] && pgrep -f -- "--socket-path $sock" >/dev/null; then echo "socket $sock"; exit 0; fi;
    if [ ! -x "$1/bin/openvscode-server" ]; then
      command -v nix-store >/dev/null || { echo "error nix isn't installed there"; exit 1; };
      nix-store --realise "$1" --add-root "$HOME/.cache/overbee/openvscode-server" >/dev/null 2>&1 || { echo "error nix couldn't fetch $1"; exit 1; };
    fi;
    pkill -f -- "--socket-path [^ ]*/editor-$4-" ; rm -f "$sock";
    setsid -f "$1/bin/openvscode-server" --socket-path "$sock" --server-base-path "$3" --without-connection-token
      --accept-server-license-terms --telemetry-level off >"$dir/editor-$4.log" 2>&1 </dev/null;
    i=0; while [ ! -S "$sock" ] && [ $i -lt 150 ]; do sleep 0.1; i=$((i+1)); done;
    if [ -S "$sock" ]; then echo "socket $sock"; else echo "error the editor didn't start, see $dir/editor-$4.log"; fi
  SH

  attr_reader :host

  def self.package
    ENV["OVERBEE_EDITOR"].presence
  end

  def self.available?
    package.present?
  end

  # Start threads and tunnel pids, by host name, as each request has its own Host
  def self.starts = @starts ||= Concurrent::Map.new
  def self.tunnels = @tunnels ||= Concurrent::Map.new

  def initialize(host)
    @host = host
  end

  def base_path
    "/editors/#{host.name}"
  end

  def url(folder)
    "#{base_path}/?#{{ folder: folder }.to_query}"
  end

  # Named for the package, so a new one gets its own server
  def socket_name
    "editor-#{host.name}-#{File.basename(self.class.package)[0, 8]}.sock"
  end

  def socket_path
    File.join(self.class.socket_dir, socket_name)
  end

  def self.socket_dir
    base = ENV["XDG_RUNTIME_DIR"].presence
    dir = base && File.directory?(base) ? File.join(base, "overbee") : Rails.root.join("tmp/editors").to_s
    FileUtils.mkdir_p(dir, mode: 0o700)
    dir
  end

  # A connection to the server, or nil when nothing answers. Checking first
  # costs a round trip, so it's for the requests a broken editor starts with.
  def connect(check: false)
    return if check && !running?
    UNIXSocket.new(socket_path)
  rescue SystemCallError
    nil
  end

  # Whether the server answers HTTP. A socket that only accepts isn't enough:
  # an ssh tunnel's near end does that even once the server it leads to has
  # gone, and then closes the connection unanswered.
  def running?
    socket = connect or return false
    socket.timeout = READY_TIMEOUT
    socket.write("HEAD #{base_path}/version HTTP/1.0\r\n\r\n")
    socket.read(5) == "HTTP/"
  rescue IOError, SystemCallError
    false
  ensure
    socket&.close
  end

  # Where starting has got to, starting it when it isn't running: "ready",
  # "starting", or "failed" with an error
  def status
    return { state: "ready" } if running?
    start = self.class.starts.compute(host.name) { |existing| existing || Thread.new { start! } }
    return { state: "starting" } if start.alive?
    self.class.starts.delete_pair(host.name, start)
    error = start.value
    error ? { state: "failed", error: error } : status
  end

  # For the proxy, when a connection fails: starts the server or tunnel again,
  # and waits a little for it
  def reconnect(timeout: READY_TIMEOUT)
    deadline = Time.current + timeout
    until (socket = connect(check: true)) || Time.current > deadline
      return if status[:state] == "failed"
      sleep 0.25
    end
    socket
  end

  def server_command(socket)
    ["#{self.class.package}/bin/openvscode-server", "--socket-path", socket, "--server-base-path", base_path,
      "--without-connection-token", "--accept-server-license-terms", "--telemetry-level", "off"]
  end

  def remote_start_command
    ["sh", "-c", REMOTE_START, "sh", self.class.package, socket_name, base_path, host.name]
  end

  def tunnel_command(remote_socket)
    ["ssh", *SSH_TUNNEL_OPTIONS, "-L", "#{socket_path}:#{remote_socket}", host.ssh]
  end

  private

  # The error, or nil once the socket answers
  def start!
    Thread.current.name = "editor-start"
    Thread.current.report_on_exception = false
    host.local? ? start_local : start_remote
  rescue => e
    Rails.logger.error "[overbee] editor on #{host.name} failed to start: #{e.class}: #{e.message}"
    "the editor couldn't start: #{e.message}"
  end

  def start_local
    # an older package's server, or one that stopped answering
    host.run("pkill", "-f", "--", "--socket-path [^ ]*/editor-#{host.name.gsub(".", "[.]")}-")
    FileUtils.rm_f(socket_path)
    log = File.join(self.class.socket_dir, "editor-#{host.name}.log")
    # A scope where configured, so restarting overbee's service leaves it be
    spawn(*host.scoped(*server_command(socket_path)), log: log)
    "the editor didn't start, see #{log}" unless ready?
  end

  def start_remote
    result = host.run(*remote_start_command, timeout: START_TIMEOUT)
    line = result.output.lines.last.to_s.strip
    return "couldn't reach #{host.name}" if line.empty?
    return line.delete_prefix("error ") unless line.start_with?("socket ")
    open_tunnel(line.delete_prefix("socket "))
  end

  # The tunnel is overbee's own, and goes when it does. A connection that
  # drops ends it, and the next request opens another.
  def open_tunnel(remote_socket)
    if (pid = self.class.tunnels.delete(host.name))
      Process.kill("TERM", pid) rescue nil
    end
    self.class.tunnels[host.name] = spawn(*tunnel_command(remote_socket))
    "couldn't open a tunnel to the editor on #{host.name}" unless ready?
  end

  def spawn(*argv, log: File::NULL)
    pid = Process.spawn(Host.child_env, *argv, unsetenv_others: true, pgroup: true,
      in: File::NULL, out: [log, "a"], err: [:child, :out])
    Process.detach(pid)
    pid
  end

  # Waits for the socket to answer
  def ready?
    deadline = Time.current + READY_TIMEOUT
    sleep 0.1 until running? || Time.current > deadline
    running?
  end
end
