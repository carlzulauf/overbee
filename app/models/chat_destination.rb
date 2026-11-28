require "net/http"
require "socket"

# An overbee a chat can be sent to (see ChatTransfer), on one of the
# enabled hosts: one that's running, found by the port it listens on, which
# says its environment, or else the overbee checkout there, whose most
# recently used database a chat goes into with `bin/rails runner`, as no
# server's there to take it.
#
# A running one's sent the chat over HTTP: here, on 127.0.0.1, or on an SSH
# host through an `ssh -L` tunnel to its 127.0.0.1, as the native and
# development servers listen on nothing else. Either is asked with the
# machine's transfer token, read over SSH.
class ChatDestination
  PORTS = {3335 => "development", 3336 => "production", 3337 => "native"}.freeze
  CHECKOUTS = ["projects/overbee"].freeze
  SCAN_TIMEOUT = 8
  SEND_TIMEOUT = 60
  # The runner boots the app, in a dev shell that may need building first
  RUNNER_TIMEOUT = 600
  TUNNEL_OPTIONS = %w[
    -N -o BatchMode=yes -o ConnectTimeout=5 -o ControlMaster=no -o ControlPath=none -o ExitOnForwardFailure=yes
  ].freeze
  RESULT = "OVERBEE-CHAT-RECEIVED "

  class Error < StandardError; end

  # Run on the host as sh -c, with the checkouts to look for as its
  # arguments: the first that's there, with the age of each database in it,
  # and the ports listened on
  SCAN_SCRIPT = <<~SH.squish
    for d in "$@"; do
      if [ -x "$HOME/$d/bin/rails" ]; then
        echo "checkout $HOME/$d";
        for f in "$HOME/$d"/storage/development.sqlite3 "$HOME/$d"/storage/native.sqlite3 "$HOME/$d"/storage/production.sqlite3; do
          [ -f "$f" ] && echo "database $(stat -c %Y "$f") $f";
        done;
        break;
      fi;
    done;
    ss -Hltn 2>/dev/null | while read -r _ _ _ local _; do echo "listen $local"; done
  SH

  attr_reader :host, :port, :environment, :checkout

  # Every enabled host's, asked at once, but this overbee
  def self.scan(hosts = Host.enabled.to_a)
    hosts.map { |host| Thread.new { Rails.application.executor.wrap { scan_host(host) } } }.flat_map(&:value)
  end

  def self.scan_host(host)
    return [] if host.offline?
    result = host.run("sh", "-c", SCAN_SCRIPT, "sh", *checkout_candidates, timeout: SCAN_TIMEOUT)
    return [] unless result.success?
    parse(host, result.output)
  end

  def self.find(host, port)
    scan_host(host).detect { it.port == port }
  end

  # Where this overbee's checkout is under home, and the usual place
  def self.checkout_candidates
    own = ChatTransfer.home_relative(Rails.root.to_s, Dir.home).delete_prefix("~/")
    [(own unless own.start_with?("/", "~")), *CHECKOUTS].compact.uniq
  end

  def self.parse(host, output)
    lines = output.lines.map(&:strip)
    checkout = lines.grep(/\Acheckout /).first&.delete_prefix("checkout ")
    listening = lines.grep(/\Alisten /).map { it[/:(\d+)\z/, 1].to_i }.uniq & PORTS.keys
    ports = host.local? ? listening - [own_port] : listening
    running = ports.sort.map { |port| new(host:, port:, environment: PORTS[port], checkout:) }
    return running if running.any? || checkout.nil?
    # Its server's up after all, as this overbee is, whose database isn't another's
    environment = newest_database(lines) || "native"
    return [] if listening.include?(PORTS.key(environment))
    [new(host:, port: nil, environment:, checkout:)]
  end

  # The environment whose database was last written
  def self.newest_database(lines)
    newest = lines.grep(/\Adatabase /).map(&:split).max_by { it[1].to_i } or return
    File.basename(newest[2], ".sqlite3")
  end

  def self.own_port = ENV.fetch("PORT", 3000).to_i

  def initialize(host:, port:, environment:, checkout:)
    @host, @port, @environment, @checkout = host, port, environment, checkout
  end

  def running? = !port.nil?
  def key = [host.name, port || "off"].join("-")

  # Sends the chat, returning what the overbee there says of the chat it made
  def send!(chat)
    payload = {transfer: ChatTransfer.export(chat)}.to_json
    running? ? post(payload) : run_runner(payload)
  rescue ChatTransfer::Error => e
    raise Error, e.message
  end

  private

  def post(payload)
    tunnel do |local_port|
      http = Net::HTTP.new("127.0.0.1", local_port)
      http.open_timeout = 5
      http.read_timeout = SEND_TIMEOUT
      response = http.post("/api/chat_imports", payload, "Content-Type" => "application/json", "Accept" => "application/json",
        "Authorization" => "Bearer #{token}")
      raise Error, "#{host.name}'s #{environment} overbee is too old to take chats. Update it." if response.is_a?(Net::HTTPNotFound)
      body = JSON.parse(response.body) rescue {} # standard:disable Style/RescueModifier
      raise Error, body["error"] || "#{host.name}'s overbee answered #{response.code}." unless response.is_a?(Net::HTTPSuccess)
      body.fetch("chat")
    end
  rescue SystemCallError, IOError, Net::OpenTimeout, Net::ReadTimeout => e
    raise Error, "Couldn't reach #{host.name}'s overbee: #{e.message}"
  end

  def token
    return ChatTransfer.token if host.local?
    result = host.run("sh", "-c", ChatTransfer::TOKEN_SCRIPT, timeout: SCAN_TIMEOUT)
    token = result.output.strip
    raise Error, "Couldn't read #{host.name}'s transfer token." unless result.success? && token.present?
    token
  end

  # The port its server's reached on from here
  def tunnel
    return yield(port) if host.local?
    local_port = TCPServer.open("127.0.0.1", 0) { it.addr[1] }
    argv = ["ssh", *TUNNEL_OPTIONS, "-L", "127.0.0.1:#{local_port}:127.0.0.1:#{port}", host.ssh]
    pid = Process.spawn(Host.child_env, *argv, unsetenv_others: true, in: File::NULL, out: File::NULL, err: File::NULL)
    wait_for_tunnel(pid, local_port)
    yield local_port
  ensure
    stop_tunnel(pid) if pid
  end

  def wait_for_tunnel(pid, local_port)
    deadline = 10.seconds.from_now
    loop do
      raise Error, "Couldn't open a tunnel to #{host.name}." if Process.waitpid(pid, Process::WNOHANG)
      TCPSocket.new("127.0.0.1", local_port).close
      return
    rescue Errno::ECONNREFUSED
      raise Error, "The tunnel to #{host.name} took too long." if Time.current > deadline
      sleep 0.1
    end
  end

  def stop_tunnel(pid)
    Process.kill("TERM", pid)
    Process.wait(pid)
  rescue Errno::ESRCH, Errno::ECHILD
    nil
  end

  # The chat goes straight into the checkout's database, with the app's own
  # ChatTransfer, in its environment: production's as its service runs it,
  # the others' in the checkout's dev shell, their database made or
  # migrated first, as their servers do on boot
  def run_runner(payload)
    argv = host.command("sh", "-c", runner_script, "sh", checkout, environment, runner_code)
    output, status = capture(argv, payload)
    line = output.lines.rfind { it.start_with?(RESULT) }
    return JSON.parse(line.delete_prefix(RESULT)).fetch("chat") if status&.success? && line
    error = output.lines.rfind { it.include?("ChatTransfer::Error") || it.include?("Error") }
    raise Error, "Couldn't add the chat to #{host.name}'s #{environment} database#{": #{error.strip.truncate(300)}" if error}"
  end

  def runner_script
    <<~SH.squish
      cd "$1" || exit 1;
      export RAILS_ENV="$2";
      if [ "$2" = production ]; then exec .runtime/bin/overbee-env bin/rails runner "$3"; fi;
      exec nix develop --command sh -c 'bin/rails db:prepare >/dev/null && exec bin/rails runner "$1"' sh "$3"
    SH
  end

  def runner_code
    %(puts "#{RESULT}" + ChatTransfer.receipt(ChatTransfer.import!(JSON.parse($stdin.read).fetch("transfer"))).to_json)
  end

  # Its output, with stderr's, and its status
  def capture(argv, input)
    Open3.popen2e(Host.child_env, *argv, unsetenv_others: true, pgroup: true) do |stdin, output, wait|
      reader = Thread.new { output.read.to_s }
      stdin.write(input)
      stdin.close
      unless wait.join(RUNNER_TIMEOUT)
        Process.kill("KILL", -wait.pid)
        raise Error, "Adding the chat on #{host.name} took too long."
      end
      [reader.value, wait.value]
    end
  end
end
