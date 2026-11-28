require "websocket/driver"
require "openssl"
require "io/console"

module RbbotCli
  # /pry: a REPL in the chat's Ruby process on overbee's host, where its
  # scripts run, so what they defined is there to look at. It's the REPL
  # page's WebSocket (overbee's ReplConnection), at /api/chats/:slug/repl
  # with the token as a bearer: what's typed goes as binary frames, the
  # terminal's bytes come back the same way, and a resize goes as a JSON
  # text frame. The terminal's raw, as the session keeps it, so Ctrl-C and
  # the rest reach Pry. It's over when Pry is (exit detaches; exit! ends the
  # process) or the socket closes.
  class Repl
    # The socket, as websocket-driver writes to it
    class Socket
      attr_reader :url

      def initialize(url, io)
        @url = url
        @io = io
      end

      def write(data) = @io.write(data)
    end

    def initialize(origin, token, slug, input: $stdin, out: $stdout)
      @origin = origin
      @token = token
      @slug = slug
      @input = input
      @out = out
      @done = false
    end

    def run
      connect
      @wake_reader, @wake_writer = IO.pipe
      previous = Signal.trap("WINCH") { @wake_writer.write_nonblock("w", exception: false) }
      @driver.start
      pump
      raise Error, "Couldn't open the chat's REPL: #{@error || "overbee closed the connection"}" unless @opened
    ensure
      Signal.trap("WINCH", previous || "DEFAULT")
      close
    end

    private

    def connect
      uri = URI(@origin)
      tcp = TCPSocket.new(uri.host, uri.port, connect_timeout: 10)
      @io = (uri.scheme == "https") ? tls(tcp, uri.host) : tcp
      rows, cols = size
      scheme = (uri.scheme == "https") ? "wss" : "ws"
      url = "#{scheme}://#{uri.host}:#{uri.port}/api/chats/#{@slug}/repl?cols=#{cols}&rows=#{rows}"
      @driver = WebSocket::Driver.client(Socket.new(url, @io), binary_data_format: :string)
      @driver.set_header("Authorization", "Bearer #{@token}") if @token
      @driver.set_header("X-Rbbot-Version", VERSION)
      @driver.on(:message) { |event| received(event.data) }
      @driver.on(:open) { @opened = true }
      @driver.on(:error) { |event| @error = event.message }
      @driver.on(:close) { @done = true }
    rescue SocketError, SystemCallError, OpenSSL::SSL::SSLError => e
      raise Error, "Couldn't reach #{@origin}: #{e.message}"
    end

    def tls(tcp, host)
      OpenSSL::SSL::SSLSocket.new(tcp, OpenSSL::SSL::SSLContext.new.tap(&:set_params)).tap do |ssl|
        ssl.hostname = host
        ssl.sync_close = true
        ssl.connect
      end
    end

    def size
      @out.winsize
    rescue
      [24, 80]
    end

    # Keys to the socket, the socket to the terminal, until it's over
    def pump
      until @done
        ready, = IO.select([@input, @io, @wake_reader], nil, nil, 1)
        next unless ready
        if ready.include?(@io)
          data = @io.read_nonblock(64 * 1024, exception: false)
          break if data.nil?
          @driver.parse(data) unless data == :wait_readable
        end
        if ready.include?(@input)
          data = @input.read_nonblock(4096, exception: false)
          break if data.nil?
          @driver.binary(data.b) unless data == :wait_readable
        end
        if ready.include?(@wake_reader)
          @wake_reader.read_nonblock(64, exception: false)
          rows, cols = size
          @driver.text(JSON.generate({type: "resize", cols: cols, rows: rows}))
        end
      end
    rescue IOError, SystemCallError
      nil
    end

    # Binary frames are the terminal's; a text frame's control, and "exit"
    # means Pry's done
    def received(data)
      if data.encoding == Encoding::BINARY
        @out.write(data)
        @out.flush
      else
        message = JSON.parse(data)
        @done = true if message["type"] == "exit"
      end
    rescue JSON::ParserError
      nil
    end

    def close
      @driver&.close
      @io&.close
    rescue IOError, SystemCallError
      nil
    end
  end
end
