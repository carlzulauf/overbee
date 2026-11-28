require "socket"

module Rbbot
  # rbbot's tools for Claude Code, as an MCP server: JSON-RPC 2.0, a message
  # a line, on a Unix socket that bin/rbbot-mcp-bridge connects Claude Code's
  # stdio to. A reply starts one before it spawns `claude`, and closes it when
  # it ends:
  #
  #   server = Rbbot::McpServer.new(context, call: handler).start
  #   server.path   # for the bridge's argument in --mcp-config
  #   server.close
  #
  # It takes a connection at a time, and answers each of its requests on a
  # thread of its own, so calls Claude Code makes at once run at once, as a
  # chat's scripts can in its Ruby process. A call goes to the handler, given its
  # name, arguments and _meta (which has Claude Code's "claudecode/toolUseId"),
  # which returns the text the model reads, or an Rbbot::Image, which goes
  # as MCP image content, after its line of text. By default that's
  # Tools.call.
  class McpServer
    PROTOCOL_VERSION = "2025-06-18"
    PARSE_ERROR = -32700
    INVALID_REQUEST = -32600
    METHOD_NOT_FOUND = -32601
    INTERNAL_ERROR = -32603
    # How much of an exception's message is passed on. One can carry a lot,
    # as ActiveRecord's carry their whole SQL.
    MESSAGE_LIMIT = 1000
    # How long #close waits for a call in progress before killing the thread
    CLOSE_WAIT = 5

    # Where sockets go: a directory only I can read, so a process that isn't
    # mine can't connect
    def self.directory
      runtime = ENV["XDG_RUNTIME_DIR"].presence
      runtime ? File.join(runtime, "overbee") : File.join(Dir.tmpdir, "overbee-#{Process.uid}")
    end

    attr_reader :context, :path, :error

    def initialize(context, call: nil, directory: self.class.directory)
      @context = context
      @handler = call || ->(name, arguments, _meta) { Tools.call(name, arguments, context) }
      @directory = directory
      @requests = []
    end

    def start
      prepare_directory
      @path = File.join(@directory, "mcp-#{SecureRandom.hex(8)}.sock")
      @listener = UNIXServer.new(@path)
      @thread = Thread.new do
        Thread.current.name = "rbbot-mcp"
        Thread.current.report_on_exception = false
        serve
      end
      self
    end

    # Stops the threads, and removes the socket. Closing the sockets wakes the
    # thread wherever it waits on them. A call still running after CLOSE_WAIT
    # (the context should have been stopped first) is killed.
    def close
      @closed = true
      @listener&.close
      @connection&.close
      @thread&.join(CLOSE_WAIT) || @thread&.kill
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + CLOSE_WAIT
      @requests.dup.each do |request|
        request.join([deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max) || request.kill
      end
      FileUtils.rm_f(@path) if @path
      self
    end

    private

    # A directory left looser than 0700 is tightened. One that's a link or
    # someone else's, as could be planted in /tmp, is refused.
    def prepare_directory
      FileUtils.mkdir_p(@directory, mode: 0o700)
      stat = File.lstat(@directory)
      raise "#{@directory} isn't a directory of mine, so it can't hold rbbot's socket" unless stat.directory? && stat.owned?
      File.chmod(0o700, @directory) unless stat.mode & 0o777 == 0o700
    end

    # One connection at a time, and another once it's gone, since Claude Code
    # starts the bridge again for its next call if the last one exited. #close
    # ends the thread quietly. Anything else is kept in #error, and logged.
    def serve
      until @closed
        @connection = @listener.accept
        converse
      end
    rescue IOError
      # the listener's closed
    rescue => e
      failed!(e)
    end

    # What the server can't go on after, kept in #error and logged, which
    # ends it, from whichever thread it happens on
    def failed!(error)
      @error ||= error
      Rails.logger.error "#{log_prefix} failed: #{error.class}: #{error.message}\n#{error.backtrace&.first(10)&.join("\n")}"
      @closed = true
      @listener&.close
      @connection&.close
    rescue IOError
      nil
    end

    # Until the peer goes away. Each request's answered on a thread of its
    # own, so calls Claude Code makes at once run at once, as scripts can in
    # a chat's Ruby process, and their answers are written a whole line at
    # a time.
    def converse
      connection = @connection
      write_lock = Mutex.new
      while (line = connection.gets)
        next if line.strip.empty?
        @requests << Thread.new(line) do |request|
          Thread.current.name = "rbbot-mcp-request"
          Thread.current.report_on_exception = false
          reply = handle(request)
          write_lock.synchronize { connection.write(reply, "\n") } if reply
        rescue IOError, Errno::EPIPE, Errno::ECONNRESET
          # the connection's gone
        rescue => e
          failed!(e)
        end
        @requests.select!(&:alive?)
      end
    rescue IOError, Errno::EPIPE, Errno::ECONNRESET
      # the connection's gone
    ensure
      connection.close unless connection.closed?
    end

    # The reply's job thread holds the executor, and with it the load
    # interlock, for the whole reply, so code can't be reloaded under this
    # thread. Wrapping each request in the executor again would take a share
    # of the interlock here, which in development waits behind a pending
    # reload, which waits for the reply, which waits on this answer. So each
    # request just checks out a database connection, and gives it back. (A
    # call waiting on my approval gives it back while it waits.)
    #
    # The answer comes back as its line of JSON, or nil for a request that
    # isn't answered. Anything that goes wrong answering one, writing its
    # JSON included, is an internal error that request gets, and the server
    # goes on to the next, so Claude Code doesn't lose rbbot for the rest of
    # the reply.
    def handle(line)
      request = begin
        JSON.parse(line)
      rescue JSON::ParserError
        return JSON.generate(failure(nil, PARSE_ERROR, "Parse error"))
      end
      reply = ActiveRecord::Base.connection_pool.with_connection { respond(request) }
      JSON.generate(reply) if reply
    rescue => e
      Rails.logger.error "#{log_prefix}'s answer failed: #{e.class}: #{e.message}\n#{e.backtrace&.first(10)&.join("\n")}"
      id = request["id"] if request.is_a?(Hash)
      JSON.generate(failure(id, INTERNAL_ERROR, "Internal error: #{message(e)}"))
    end

    # A notification has no id, and a message with no method is a response,
    # to requests this server doesn't make, so neither is answered
    def respond(request)
      return failure(nil, INVALID_REQUEST, "Invalid Request") unless request.is_a?(Hash)
      return unless request.key?("id") && request.key?("method")
      params = request["params"].is_a?(Hash) ? request["params"] : {}
      result = case request["method"]
      when "initialize" then initialized(params)
      when "tools/list" then {tools: Tools.available(context).map { |tool| tool.to_mcp(context) }}
      when "tools/call" then call_tool(params)
      when "ping" then {}
      else return failure(request["id"], METHOD_NOT_FOUND, "Method not found")
      end
      {jsonrpc: "2.0", id: request["id"], result:}
    end

    def initialized(params)
      {protocolVersion: params["protocolVersion"].presence || PROTOCOL_VERSION,
       capabilities: {tools: {}}, serverInfo: {name: "rbbot", version: "1"}}
    end

    # A handler that raises is a failed call the model is told about, not
    # the end of the server
    def call_tool(params)
      name = params["name"].to_s
      result = begin
        @handler.call(name, params["arguments"] || {}, params["_meta"] || {})
      rescue => e
        Rails.logger.error "#{log_prefix}'s #{name} call failed: #{e.class}: #{e.message}\n#{e.backtrace&.first(10)&.join("\n")}"
        "Error: #{message(e)}"
      end
      return {content: [{type: "text", text: utf8(result.to_s)}, result.to_mcp], isError: false} if result.is_a?(Image)
      text = utf8(result.to_s)
      {content: [{type: "text", text:}], isError: text.start_with?("Error:")}
    end

    def message(error) = utf8(error.message).truncate(MESSAGE_LIMIT)

    # Text JSON can carry. scrub alone won't do: it leaves a binary string,
    # as an exception from a C extension can have for its message, as it is,
    # and JSON can't write one with bytes past ASCII.
    def utf8(string)
      string = string.dup.force_encoding(Encoding::UTF_8) if string.encoding == Encoding::BINARY
      string.encode(Encoding::UTF_8, invalid: :replace, undef: :replace).scrub
    end

    def failure(id, code, message)
      {jsonrpc: "2.0", id:, error: {code:, message:}}
    end

    def log_prefix
      context.chat ? "[rbbot] chat #{context.chat.id}'s MCP server" : "[rbbot] MCP server"
    end
  end
end
