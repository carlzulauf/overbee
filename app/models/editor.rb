require "socket"

# openvscode-server on a host, which overbee proxies under /editors/<host>.
#
# There's one server per host, opening whichever folder its URL names. It
# listens on a socket in a private directory, which overbee connects to. On
# this machine that's the server's own socket; for an SSH host, it's the near
# end of an `ssh -L` tunnel to the server's socket over there. The server is
# the nix store path overbee was built with (OVERBEE_EDITOR, editor/default.nix,
# with its extensions), which overbee copies to an SSH host with `nix copy` the
# first time, the host fetching what it can from the binary cache. So an SSH
# host only needs nix, trusting its user to add to the store.
#
# Servers outlive overbee, so a restart finds them running. Each one stops
# itself once it's idle: VS Code gives a window that's lost its connection
# GRACE to come back, keeping its extension host (where search, language
# features and VS Code's own terminals run) until then, and the server exits
# 5 minutes after its last extension host has gone. An editor left open past
# that is asked to reload, as it would be after the grace anyway, and its
# reconnect starts the server again. Starting takes a while, the first copy
# to an SSH host most of all, so it happens in a thread the editor page polls.
class Editor
  # The first copy of the package over a slow link
  START_TIMEOUT = 300
  # Servers and tunnels are up in about a second once the package is there
  READY_TIMEOUT = 15
  # How long a window that's lost its connection can come back to its session
  GRACE = 24.hours
  # The editor's default settings
  SETTINGS = Rails.root.join("editor/settings.json")
  # Where overbee's extension sends the editor's page for overbee's own pages,
  # a domain that's never anyone's (editor/extension/extension.js)
  LINKS = "https://overbee.invalid"
  SSH_TUNNEL_OPTIONS = %w(
    -N -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=15 -o ServerAliveCountMax=3
    -o ControlMaster=no -o ControlPath=none -o ExitOnForwardFailure=yes -o StreamLocalBindUnlink=yes
  )

  # Run on an SSH host as sh -c, with the package, socket name and host name
  # as $1 to $3, and the server's options after. It says "missing" when the
  # host hasn't the package, for overbee to copy it there and run it again.
  # Errors are printed rather than exited with, as Host#run doesn't read
  # stderr. On one line, as any login shell passes it on.
  REMOTE_START = <<~SH.squish
    pkg="$1"; name="$2"; host="$3"; shift 3;
    dir="${XDG_RUNTIME_DIR:-$HOME/.cache}/overbee"; mkdir -p "$dir" "$HOME/.cache/overbee" && chmod 700 "$dir" || exit 1;
    sock="$dir/$name";
    if [ -S "$sock" ] && pgrep -f -- "--socket-path $sock" >/dev/null; then echo "socket $sock"; exit 0; fi;
    if [ ! -x "$pkg/bin/openvscode-server" ]; then
      command -v nix-store >/dev/null || { echo "error nix isn't installed there"; exit 1; };
      echo missing; exit 0;
    fi;
    root="$HOME/.cache/overbee/openvscode-server";
    [ "$(readlink "$root")" = "$pkg" ] || nix-store --realise "$pkg" --add-root "$root" >/dev/null 2>&1 || true;
    pkill -f -- "--socket-path [^ ]*/editor-$host-[0-9a-f]{8}[.]sock" ; rm -f "$dir/editor-$host-"????????.sock;
    setsid -f "$pkg/bin/openvscode-server" --socket-path "$sock" "$@" >"$dir/editor-$host.log" 2>&1 </dev/null;
    i=0; while [ ! -S "$sock" ] && [ $i -lt 150 ]; do sleep 0.1; i=$((i+1)); done;
    if [ -S "$sock" ]; then echo "socket $sock"; else echo "error the editor didn't start, see $dir/editor-$host.log"; fi
  SH

  attr_reader :host

  def self.package
    ENV["OVERBEE_EDITOR"].presence
  end

  def self.available?
    package.present?
  end

  def self.settings
    JSON.parse(SETTINGS.read, allow_comments: true)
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

  # Named for the package and the options, so a change to either gets a new
  # server, and the start puts the old one away
  def socket_name
    "editor-#{host.name}-#{Digest::SHA256.hexdigest([self.class.package, *server_options].join(" "))[0, 8]}.sock"
  end

  def socket_path
    File.join(self.class.socket_dir, socket_name)
  end

  def self.socket_dir
    base = ENV["XDG_RUNTIME_DIR"].presence
    dir = if base && File.directory?(base)
      File.join(base, "overbee")
    else
      File.join(ENV["XDG_CACHE_HOME"].presence || File.expand_path("~/.cache"), "overbee/editors")
    end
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

  # Stops the host's server now, rather than once it's idle, and the tunnel
  # to it. Any other editor open on the host is asked to reload, which starts
  # it again.
  def stop
    host.run("pkill", "-f", "--", server_pattern)
    if (pid = self.class.tunnels.delete(host.name))
      Process.kill("TERM", pid) rescue nil
    end
    remove_sockets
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

  # Everything but the socket, which differs on an SSH host
  def server_options
    ["--server-base-path", base_path, "--without-connection-token", "--accept-server-license-terms",
      "--telemetry-level", "off", "--enable-remote-auto-shutdown", "--reconnection-grace-time", GRACE.to_i.to_s]
  end

  def server_command(socket)
    ["#{self.class.package}/bin/openvscode-server", "--socket-path", socket, *server_options]
  end

  def remote_start_command
    ["sh", "-c", REMOTE_START, "sh", self.class.package, socket_name, host.name, *server_options]
  end

  # Copies the package to an SSH host, which fetches what's in the binary
  # cache itself. What's built here isn't signed, which a trusted user's copy
  # doesn't need.
  def copy_command
    ["nix", "copy", "--no-check-sigs", "--substitute-on-destination", "--to", "ssh-ng://#{host.ssh}", self.class.package]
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
    host.run("pkill", "-f", "--", server_pattern)
    remove_sockets
    log = File.join(self.class.socket_dir, "editor-#{host.name}.log")
    # A scope where configured, so restarting overbee's service leaves it be
    spawn(*host.scoped(*server_command(socket_path)), log: log)
    "the editor didn't start, see #{log}" unless ready?
  end

  def start_remote
    line = run_remote_start
    if line == "missing"
      error = copy_to_host and return error
      line = run_remote_start
    end
    return "couldn't reach #{host.name}" if line.empty?
    return line.delete_prefix("error ") unless line.start_with?("socket ")
    open_tunnel(line.delete_prefix("socket "))
  end

  # The host's servers, whatever their package or options, by the socket they
  # were started with
  def server_pattern
    "--socket-path [^ ]*/editor-#{host.name.gsub(".", "[.]")}-[0-9a-f]{8}[.]sock"
  end

  # This one, and any an older package's server left
  def remove_sockets
    FileUtils.rm_f(Dir.glob(File.join(self.class.socket_dir, "editor-#{host.name}-????????.sock")))
  end

  def run_remote_start
    host.run(*remote_start_command, timeout: START_TIMEOUT).output.lines.last.to_s.strip
  end

  # The error, or nil once it's there
  def copy_to_host
    Tempfile.create("overbee-editor-copy") do |log|
      env = Host.child_env.merge("NIX_SSHOPTS" => Host::SSH_OPTIONS.join(" "))
      pid = Process.spawn(env, *copy_command, unsetenv_others: true, pgroup: true, in: File::NULL, out: log.path, err: [:child, :out])
      copy = Process.detach(pid)
      unless copy.join(START_TIMEOUT)
        Process.kill("KILL", -pid) rescue nil
        return "copying the editor to #{host.name} took too long"
      end
      return if copy.value.success?
      "couldn't copy the editor to #{host.name}: #{File.read(log.path).lines.last.to_s.strip}"
    end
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
