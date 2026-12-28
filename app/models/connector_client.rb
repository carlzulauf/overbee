# A connection to a connector's MCP server, with the mcp gem's MCP::Client
# over streamable HTTP, sending the connector's header or OAuth tokens. It
# connects on first use, so building one costs nothing, and a reply keeps
# one per connector until it ends (see Rbbot::Context#connector_client).
#
# Calls on one connection go one at a time. Each has the connector's
# timeout, and #cancel, from another thread, cancels the one that's going
# (sending notifications/cancelled) and refuses any more, as Stop does.
#
# Whatever goes wrong comes out as an Error with a message for people, and a
# server that wants signing in as SignInNeeded.
class ConnectorClient
  class Error < StandardError; end
  class SignInNeeded < Error; end

  # Seconds a request has
  TIMEOUT = 60
  OPEN_TIMEOUT = 10

  Listing = Data.define(:server_info, :instructions, :tools)

  # Who's asking, in initialize
  CLIENT_INFO = {name: "overbee", version: Rails.root.join("VERSION").read.strip}.freeze

  # Yields a client, closed after
  def self.open(connector)
    client = new(connector)
    yield client
  ensure
    client&.close
  end

  attr_reader :connector

  def initialize(connector, timeout: TIMEOUT)
    @connector = connector
    @timeout = timeout
    @lock = Mutex.new
    @cancellation = MCP::Cancellation.new
  end

  # The server's identity, instructions and tools, each tool as tools/list
  # gave it
  def listing
    request do |client|
      info = client.server_implementation.to_h.slice("name", "title", "version")
      tools = client.tools(cancellation: @cancellation).map { |tool| tool_hash(tool) }
      Listing.new(server_info: info.merge("protocolVersion" => client.protocol_version).compact, instructions: client.instructions.presence, tools:)
    end
  end

  # Calls a tool, returning tools/call's result: content blocks, maybe
  # structuredContent, and isError
  def call_tool(name, arguments)
    request do |client|
      response = client.call_tool(name:, arguments:, cancellation: @cancellation)
      response["result"] || raise(Error, "#{connector.name} answered #{name} without a result")
    end
  end

  # From another thread
  def cancel
    @cancellation.cancel(reason: "Stopped") unless @cancellation.cancelled?
  end

  def close
    @lock.synchronize do
      @client&.transport&.close
    rescue => e
      Rails.logger.info "[rbbot] closing #{connector.name}'s connection: #{e.class}: #{e.message}"
    ensure
      @client = nil
    end
  end

  private

  def request
    @lock.synchronize do
      raise Error, "Stopped" if @cancellation.cancelled?
      yield connected
    end
  rescue MCP::Client::OAuth::Flow::AuthorizationPendingError
    raise SignInNeeded, "#{connector.name} needs signing in."
  rescue MCP::CancelledError
    raise Error, "Stopped"
  rescue MCP::Client::ServerError => e
    raise Error, "#{connector.name} answered with an error: #{e.message}"
  rescue MCP::Client::RequestHandlerError => e
    raise sign_in_needed?(e) ? SignInNeeded.new("#{connector.name} needs signing in.") : Error.new(describe(e))
  rescue MCP::Client::OAuth::Flow::AuthorizationError => e
    raise Error, "Signing in to #{connector.name} failed: #{e.message}"
  rescue Error
    raise
  rescue Faraday::Error, MCP::Client::ValidationError, JSON::ParserError, SystemCallError, IOError, OpenSSL::SSL::SSLError, Timeout::Error, ArgumentError => e
    raise Error, "Couldn't reach #{connector.name}: #{e.message}"
  end

  def connected
    @client ||= MCP::Client.new(transport:).tap do |client|
      client.connect(client_info: CLIENT_INFO, mode: :legacy)
    end
  end

  def transport
    headers = connector.header? ? {connector.header_name => connector.header_value} : {}
    oauth = Connector::OauthStorage.new(connector).provider if connector.oauth?
    MCP::Client::HTTP.new(url: connector.url, headers:, oauth:) do |faraday|
      faraday.options.timeout = @timeout
      faraday.options.open_timeout = OPEN_TIMEOUT
    end
  end

  def tool_hash(tool)
    {"name" => tool.name, "title" => tool.title, "description" => tool.description, "inputSchema" => tool.input_schema,
     "annotations" => tool.annotations}.compact
  end

  def sign_in_needed?(error)
    error.error_type == :unauthorized
  end

  def describe(error)
    original = error.original_error
    return "Couldn't reach #{connector.name}: #{original.message}" if original.is_a?(Faraday::ConnectionFailed) || original.is_a?(Faraday::TimeoutError)
    status = original.try(:response)&.dig(:status)
    "#{connector.name}: #{error.message}#{" (HTTP #{status})" if status}"
  end
end
