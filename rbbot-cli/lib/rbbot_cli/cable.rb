require "websocket/driver"
require "openssl"

module RbbotCli
  # A chat's events from overbee's ChatChannel, over Action Cable's JSON
  # protocol, on a WebSocket with the token as a bearer. It runs in a
  # thread of its own, hands each event to on_event, and reconnects by
  # itself, backing off up to MAX_BACKOFF seconds, saying so with on_state
  # (:connecting, :connected, :disconnected), and :subscribed each time the
  # subscription's confirmed, so the session can fetch what it missed.
  class Cable
    MAX_BACKOFF = 10
    # Action Cable pings every 3 seconds; one quiet this long is gone
    STALE = 10

    # The socket, as websocket-driver writes to it
    class Socket
      attr_reader :url

      def initialize(url, io)
        @url = url
        @io = io
      end

      def write(data) = @io.write(data)
    end

    def initialize(origin, token, slug, on_event:, on_state:)
      @origin = origin
      @token = token
      @slug = slug
      @on_event = on_event
      @on_state = on_state
      @identifier = JSON.generate({channel: "ChatChannel", slug: slug})
      @stopped = false
    end

    def start
      @thread = Thread.new { run }
      self
    end

    def stop
      @stopped = true
      begin
        @io&.close
      rescue
        nil
      end
      @thread&.join(1)
    end

    private

    def run
      backoff = 0.5
      until @stopped
        @on_state.call(:connecting)
        begin
          connect
          backoff = 0.5 if @confirmed
        rescue
          nil
        end
        break if @stopped
        @on_state.call(:disconnected)
        sleep backoff
        backoff = [backoff * 2, MAX_BACKOFF].min
      end
    end

    def connect
      @confirmed = false
      uri = URI(@origin)
      tcp = TCPSocket.new(uri.host, uri.port, connect_timeout: 5)
      @io = if uri.scheme == "https"
        OpenSSL::SSL::SSLSocket.new(tcp, OpenSSL::SSL::SSLContext.new.tap(&:set_params)).tap do |ssl|
          ssl.hostname = uri.host
          ssl.sync_close = true
          ssl.connect
        end
      else
        tcp
      end
      url = "#{(uri.scheme == "https") ? "wss" : "ws"}://#{uri.host}:#{uri.port}/cable"
      driver = WebSocket::Driver.client(Socket.new(url, @io), protocols: ["actioncable-v1-json"])
      driver.set_header("Authorization", "Bearer #{@token}") if @token
      driver.set_header("X-Rbbot-Version", VERSION)
      driver.on(:message) { |event| received(driver, JSON.parse(event.data)) }
      driver.on(:close) {
        begin
          @io.close
        rescue
          nil
        end
      }
      driver.start
      @heard = Time.now
      loop do
        break if @stopped
        ready = IO.select([@io], nil, nil, 1)
        if ready
          data = @io.read_nonblock(64 * 1024, exception: false)
          break if data.nil?
          next if data == :wait_readable
          @heard = Time.now
          driver.parse(data)
        elsif Time.now - @heard > STALE
          break
        end
      end
    ensure
      begin
        @io&.close
      rescue
        nil
      end
    end

    def received(driver, message)
      case message["type"]
      when "welcome"
        driver.text(JSON.generate({command: "subscribe", identifier: @identifier}))
      when "confirm_subscription"
        @confirmed = true
        @on_state.call(:connected)
        @on_state.call(:subscribed)
      when "reject_subscription"
        @on_state.call(:rejected)
        @stopped = true
      when "disconnect"
        begin
          @io.close
        rescue
          nil
        end
      when "ping", nil
        @on_event.call(message["message"]) if message["identifier"] == @identifier && message["message"]
      end
    end
  end
end
