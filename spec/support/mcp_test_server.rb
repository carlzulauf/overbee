# An MCP server for connectors to talk to (see Connector): the mcp gem's
# own MCP::Server, over its streamable HTTP transport, served by WebMock
# from a Rack app, so ConnectorClient goes through its real HTTP path.
#
#   stub_mcp_server("https://mcp.example.test/mcp")
#   stub_mcp_server(url, token: "secret")   # 401 without Authorization: Bearer secret
module McpTestServer
  TOOLS = [
    MCP::Tool.define(name: "echo", description: "Says it back", annotations: {read_only_hint: true},
      input_schema: {properties: {text: {type: "string"}}, required: ["text"]}) do |text:, server_context: nil|
      MCP::Tool::Response.new([{type: "text", text: "echo: #{text}"}])
    end,
    MCP::Tool.define(name: "write_thing", description: "Writes a thing", annotations: {destructive_hint: true},
      input_schema: {properties: {name: {type: "string"}}}) do |server_context: nil, **arguments|
      MCP::Tool::Response.new([{type: "text", text: "wrote #{arguments[:name]}"}])
    end,
    MCP::Tool.define(name: "fails", description: "Always fails") do |server_context: nil|
      MCP::Tool::Response.new([{type: "text", text: "that went wrong"}], error: true)
    end,
    MCP::Tool.define(name: "structured", description: "Gives structured content only") do |server_context: nil|
      MCP::Tool::Response.new([], structured_content: {"rows" => [{"n" => 1}]})
    end
  ].freeze

  def mcp_server_app(tools: TOOLS, instructions: "Use echo to echo.")
    server = MCP::Server.new(name: "test-mcp", title: "Test MCP", version: "1.2.3", instructions:, tools:)
    MCP::Server::Transports::StreamableHTTPTransport.new(server, stateless: true, enable_json_response: true, dns_rebinding_protection: false)
  end

  def stub_mcp_server(url, token: nil, **)
    app = mcp_server_app(**)
    guarded = lambda do |env|
      next [401, {"www-authenticate" => %(Bearer error="invalid_token")}, ["unauthorized"]] if token && env["HTTP_AUTHORIZATION"] != "Bearer #{token}"
      app.call(env)
    end
    stub_request(:any, url).to_rack(guarded)
  end
end
