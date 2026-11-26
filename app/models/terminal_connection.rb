require "pty"
require "io/console"
require "io/wait"

# One browser's WebSocket joined to one PTY, on a socket hijacked from Puma.
#
# Binary frames carry terminal bytes in both directions, and text frames carry
# JSON control messages. Three threads each own one direction of work, so a
# slow browser, a slow tmux command and a flood of output can't hold up each
# other. tmux is the source of truth, so a dropped connection loses nothing:
# the PTY and its `tmux attach` go away, and the session carries on.
class TerminalConnection
  PING_INTERVAL = 25  # inside nginx's 60s proxy timeout
  SILENCE_LIMIT = 60  # phones vanish without closing their sockets
  WRITE_TIMEOUT = 60
  WINDOW_REFRESH = 2
  # small enough that Ctrl-C isn't stuck behind much output in flight
  OUTPUT_CHUNK = 16 * 1024
  INPUT_CHUNK = 16 * 1024
  MAX_SCROLL = 200

  attr_reader :env, :host, :session

  @connections = Set.new
  @lock = Mutex.new
  @latencies = []

  class << self
    def register(connection) = @lock.synchronize { @connections << connection }
    def unregister(connection) = @lock.synchronize { @connections.delete(connection) }
    def count = @lock.synchronize { @connections.size }

    # Keystroke frame arriving to the first PTY bytes going back, in seconds
    def record_latency(seconds)
      @lock.synchronize do
        @latencies << seconds
        @latencies.shift if @latencies.size > 5000
      end
    end

    def latency_report
      sorted = @lock.synchronize { @latencies.sort }
      return {samples: 0} if sorted.empty?
      percentile = ->(fraction) { (sorted[(sorted.size * fraction).floor.clamp(0, sorted.size - 1)] * 1000).round(2) }
      {samples: sorted.size, p50_ms: percentile[0.5], p99_ms: percentile[0.99], max_ms: (sorted.last * 1000).round(2)}
    end

    def reset_latencies! = @lock.synchronize { @latencies.clear }
  end

  # Takes over the request's socket. The caller returns right after this.
  def self.start(env, **options)
    new(env, **options).tap(&:start)
  end

  def initialize(env, host:, session:, command:, cols:, rows:)
    @env, @host, @session, @command = env, host, session, command
    @cols, @rows = cols.to_i.clamp(10, 500), rows.to_i.clamp(4, 300)
    @write_lock = Mutex.new
    @close_lock = Mutex.new
    @closed = false
    @control = Thread::Queue.new
    @last_heard = now
    @keystroke_at = nil
    @windows_sent = nil
  end

  # websocket-driver's view of the socket
  def url
    scheme = (env["HTTP_X_FORWARDED_PROTO"] == "https") ? "wss" : "ws"
    "#{scheme}://#{env["HTTP_HOST"]}#{env["REQUEST_URI"]}"
  end

  # Called by the driver, for every frame and the handshake, from any thread.
  # Never blocks forever on a socket nobody's reading.
  def write(data)
    @write_lock.synchronize do
      offset = 0
      while offset < data.bytesize
        written = @socket.write_nonblock(data.byteslice(offset..), exception: false)
        if written == :wait_writable
          raise IOError, "write timed out" unless @socket.wait_writable(WRITE_TIMEOUT)
        else
          offset += written
        end
      end
    end
    data.bytesize
  rescue IOError, SystemCallError
    shutdown
    0
  end

  def start
    @socket = env["rack.hijack"].call
    tune_socket
    @driver = WebSocket::Driver.rack(self, max_length: 8 * 1024 * 1024, binary_data_format: :string)
    @driver.on(:message) { |message| receive(message.data, binary: binary?(message)) }
    @driver.on(:close) { shutdown }
    spawn_pty
    self.class.register(self)
    @driver.start
    @threads = [
      spawn_thread("output") { pump_output },
      spawn_thread("input") { pump_input },
      spawn_thread("control") { pump_control }
    ]
  end

  private

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Keystrokes and their echoes are tiny, so they can't wait for a full packet.
  # Puma corks sockets while it writes responses, and doesn't uncork a hijacked one.
  def tune_socket
    return unless @socket.respond_to?(:setsockopt)
    @socket.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1)
    @socket.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_CORK, 0)
  rescue SystemCallError
    nil
  end

  def spawn_pty
    @pty_read, @pty_write, @pid = PTY.spawn(Host.child_env, *@command, unsetenv_others: true)
    @pty_write.sync = true
    @pty_read.winsize = [@rows, @cols]
  end

  def spawn_thread(name)
    Thread.new do
      Thread.current.name = "terminal-#{name}"
      Thread.current.report_on_exception = false
      begin
        yield
      rescue IOError, SystemCallError, ClosedQueueError
        # the socket or PTY went away, which shutdown deals with
      rescue => e
        Rails.logger.error "[overbee] terminal #{name} thread failed: #{e.class}: #{e.message}"
      ensure
        shutdown
      end
    end
  end

  # PTY to browser. The blocking write gives natural backpressure: when the
  # socket fills up, this stops reading and tmux slows down.
  def pump_output
    loop do
      data = @pty_read.readpartial(OUTPUT_CHUNK)
      if (keystroke = @keystroke_at)
        @keystroke_at = nil
        self.class.record_latency(now - keystroke)
      end
      @driver.binary(data.b)
    end
  rescue EOFError, Errno::EIO
    finish_session
  end

  # Browser to PTY
  def pump_input
    loop do
      data = @socket.readpartial(INPUT_CHUNK)
      @last_heard = now
      @driver.parse(data)
    end
  rescue EOFError
    nil
  end

  # Pings, liveness and anything that shells out to tmux
  def pump_control
    next_ping = now + PING_INTERVAL
    next_windows = now
    until closed?
      wait = [next_ping, next_windows].min - now
      message = @control.pop(timeout: [wait, 0].max)
      perform(*coalesce(message)) if message

      moment = now
      return shutdown if moment - @last_heard > SILENCE_LIMIT
      if moment >= next_ping
        next_ping = moment + PING_INTERVAL
        @driver.ping unless @write_lock.locked?
      end
      if moment >= next_windows
        next_windows = moment + WINDOW_REFRESH
        send_windows
      end
    end
  end

  def receive(data, binary:)
    return write_to_pty(data, keystroke: true) if binary
    message = JSON.parse(data)
    case message["type"]
    when "resize" then resize(message["cols"], message["rows"])
    when "ping" then send_control(type: "pong", id: message["id"])
    when "scroll", "select_window" then @control << message
    end
  rescue JSON::ParserError
    nil
  end

  def write_to_pty(bytes, keystroke: false)
    @keystroke_at ||= now if keystroke
    @pty_write.syswrite(bytes)
  end

  def resize(cols, rows)
    @pty_read.winsize = [rows.to_i.clamp(4, 300), cols.to_i.clamp(10, 500)]
  end

  # Swipes arrive much faster than tmux commands should run
  def coalesce(message)
    return [message] unless message["type"] == "scroll"
    lines = message["lines"].to_i
    pending = []
    while (next_message = @control.pop(timeout: 0))
      if next_message["type"] == "scroll"
        lines += next_message["lines"].to_i
      else
        pending << next_message
      end
    end
    [{"type" => "scroll", "lines" => lines.clamp(-MAX_SCROLL, MAX_SCROLL)}, *pending]
  end

  def perform(*messages)
    messages.each do |message|
      case message["type"]
      when "scroll" then host.tmux.scroll(session, message["lines"]) unless message["lines"].zero?
      when "select_window"
        host.tmux.select_window(session, message["index"])
        send_windows
      end
    end
  end

  def send_windows
    windows = host.tmux.windows(session)
    return if windows == @windows_sent
    @windows_sent = windows
    send_control(type: "windows", windows: windows)
  end

  def send_control(payload)
    @driver.text(payload.to_json)
  end

  # tmux let go of the terminal: the session ended, or was detached from
  def finish_session
    send_control(type: "exit", session_alive: host.tmux.exists?(session))
    @driver.close
  end

  def binary?(message)
    message.data.encoding == Encoding::BINARY
  end

  def closed?
    @close_lock.synchronize { @closed }
  end

  # Safe from any thread, any number of times, and never waits on the socket.
  # Closing the IOs is what unblocks the other threads.
  def shutdown
    @close_lock.synchronize do
      return if @closed
      @closed = true
    end
    self.class.unregister(self)
    @control.close
    [@socket, @pty_read, @pty_write].compact.each { |io|
      begin
        io.close
      rescue
        nil
      end
    }
    reap
  end

  def reap
    return unless @pid
    waiter = Process.detach(@pid)
    signal("HUP")
    return if waiter.join(2)
    signal("KILL")
    waiter.join(2)
  end

  def signal(name)
    Process.kill(name, @pid)
  rescue Errno::ESRCH
    nil
  end
end
