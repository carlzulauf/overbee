# One browser request passed through to an editor server, on a socket
# hijacked from Puma, so neither a slow asset nor a long-lived WebSocket holds
# up one of its threads.
#
# A WebSocket keeps its upgraded connection, piped both ways until either side
# closes. Anything else goes as HTTP/1.0, so the server answers without
# chunking and closes once it's done, and the browser reads to the close.
# The workbench's own page is the one response read whole first, as it's
# where its options go, like the theme as a configuration default, and
# overbee's script for it.
class EditorProxy
  CHUNK = 64 * 1024
  # The editor's protocol sends keep-alives every few seconds
  IDLE_TIMEOUT = 120
  # Version is Puma's, not the browser's
  HOP_BY_HOP = %w[connection keep-alive proxy-connection proxy-authorization te trailer transfer-encoding upgrade version]
  CONDITIONAL = %w[if-none-match if-modified-since]
  CONFIGURATION = /(<meta id="vscode-workbench-web-configuration" data-settings=")([^"]*)(")/

  # Takes over the request's socket. The caller returns right after this.
  def self.start(env, upstream:, path:, workbench: nil, script: nil)
    new(env, upstream:, path:, workbench:, script:).tap(&:start)
  end

  def initialize(env, upstream:, path:, workbench:, script:)
    @env, @upstream, @path, @workbench, @script = env, upstream, path, workbench, script
    @websocket = WebSocket::Driver.websocket?(env)
  end

  def start
    head = request_head
    body = request_body
    @client = @env["rack.hijack"].call
    tune(@client)
    [@client, @upstream].each { |io| io.timeout = IDLE_TIMEOUT }
    Thread.new do
      Thread.current.name = "editor-proxy"
      Thread.current.report_on_exception = false
      relay(head, body)
    rescue => e
      Rails.logger.error "[overbee] editor proxy failed: #{e.class}: #{e.message}"
    ensure
      close
    end
  end

  # The request as the server will see it. Host stays the browser's, which the
  # workbench takes as the server's address.
  def request_head
    lines = ["#{@env["REQUEST_METHOD"]} #{@path} #{@websocket ? "HTTP/1.1" : "HTTP/1.0"}"]
    headers.each { |name, value| lines << "#{name}: #{value}" }
    lines.join("\r\n") + "\r\n\r\n"
  end

  def headers
    headers = @env.filter_map do |key, value|
      next unless key.start_with?("HTTP_") && value.is_a?(String)
      [key.delete_prefix("HTTP_").split("_").map(&:capitalize).join("-"), value]
    end.to_h
    headers.reject! { |name, _| HOP_BY_HOP.include?(name.downcase) }
    if @websocket
      headers["Connection"] = "Upgrade"
      headers["Upgrade"] = @env["HTTP_UPGRADE"]
    end
    # the workbench's page is rewritten, so it has to arrive whole, as text
    headers.reject! { |name, _| name == "Accept-Encoding" || CONDITIONAL.include?(name.downcase) } if @workbench
    headers["Cookie"] = cookies if headers.key?("Cookie")
    headers.delete("Cookie") if headers["Cookie"].blank?
    headers["Content-Type"] = @env["CONTENT_TYPE"] if @env["CONTENT_TYPE"].present?
    headers["Content-Length"] = request_body.bytesize.to_s if request_body.present? || @env["CONTENT_LENGTH"].present?
    headers
  end

  # Overbee's own cookies, its session's most of all, stay with overbee
  def cookies
    @env["HTTP_COOKIE"].split(/;\s*/).reject { |cookie| cookie.start_with?("overbee_") }.join("; ")
  end

  def request_body
    @request_body ||= begin
      input = @env["rack.input"]
      input&.rewind
      input&.read.to_s
    end
  end

  private

  def relay(head, body)
    @upstream.write(head, body)
    if @websocket
      browser = Thread.new { pump(@client, @upstream) }
      pump(@upstream, @client)
      browser.kill
    elsif @workbench
      @client.write(configure(read_all(@upstream)))
    else
      pump(@upstream, @client)
    end
  end

  def pump(from, to)
    loop { to.write(from.readpartial(CHUNK)) }
  rescue IOError, SystemCallError
    nil
  ensure
    # the other direction is left blocked on a socket only closing can wake
    close
  end

  def read_all(io)
    data = String.new(encoding: Encoding::BINARY)
    loop { data << io.readpartial(CHUNK) }
  rescue EOFError
    data
  end

  # Merges overbee's options into the workbench's, configuration defaults and
  # all, and fixes up the length to suit. Any other response passes as it came.
  def configure(response)
    head, body = response.dup.force_encoding(Encoding::UTF_8).split("\r\n\r\n", 2)
    return response unless body && head.start_with?("HTTP/1.1 200", "HTTP/1.0 200")
    body = body.sub(CONFIGURATION) do
      settings = JSON.parse(CGI.unescapeHTML($2)).deep_merge(@workbench)
      "#{$1}#{CGI.escapeHTML(settings.to_json)}#{$3}"
    end
    # First, so it's in place before the workbench's own scripts. The page's
    # policy allows scripts from its own origin, which is overbee's.
    body = body.sub(/<head>/i) { %(#{$&}\n<script src="#{CGI.escapeHTML(@script)}"></script>) } if @script
    head = head.lines.reject { |line| line.match?(/\Acontent-length:/i) }.join.chomp
    "#{head}\r\nContent-Length: #{body.bytesize}\r\n\r\n#{body}"
  rescue JSON::ParserError, ArgumentError
    response
  end

  def tune(socket)
    socket.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1) if socket.is_a?(TCPSocket)
  rescue SystemCallError
    nil
  end

  def close
    [@client, @upstream].each { |io|
      begin
        io&.close
      rescue
        nil
      end
    }
  end
end
