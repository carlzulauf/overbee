require "rails_helper"
require "support/mcp_test_server"

RSpec.describe Connector do
  include McpTestServer

  let(:url) { "https://mcp.example.test/mcp" }

  it "takes its slug from its name, and finds another when that's taken" do
    expect(Connector.create!(name: "N2", url:).slug).to eq("n2")
    expect(Connector.create!(name: "Monday Work!", url:).slug).to eq("monday_work")
    expect(Connector.create!(name: "N2!", url:).slug).to eq("n2_2")
    expect(Connector.new(name: "n2", url:)).not_to be_valid
  end

  it "needs an http(s) URL, and a header value when it signs in with one, named Authorization unless it's named" do
    expect(Connector.new(name: "x", url: "ftp://x").tap(&:valid?).errors[:url]).to be_present
    connector = Connector.new(name: "x", url:, auth: "header")
    expect(connector.tap(&:valid?).errors[:header_value]).to be_present
    expect(connector.header_name).to eq("Authorization")
  end

  describe "#refresh" do
    it "lists the server's tools, all off, with what it says of itself" do
      stub_mcp_server(url)
      connector = Connector.create!(name: "Test", url:, auth: "none")

      expect(connector.refresh).to be(true)
      expect(connector).to be_connected
      expect(connector.server_info).to include("name" => "test-mcp", "title" => "Test MCP", "version" => "1.2.3")
      expect(connector.server_label).to eq("Test MCP 1.2.3")
      expect(connector.instructions).to eq("Use echo to echo.")
      expect(connector.tool_list.map { it["name"] }).to eq(%w[echo write_thing fails structured])
      expect(connector.tool_list.first).to include("description" => "Says it back", "inputSchema" => hash_including("required" => ["text"]))
      expect(connector.read_only?(connector.tool_list.first)).to be(true)
      expect(connector.enabled_tools).to be_empty
    end

    it "sends its header" do
      stub_mcp_server(url, token: "secret")
      connector = Connector.create!(name: "Test", url:, auth: "header", header_value: "Bearer secret")
      expect(connector.refresh).to be(true)
    end

    it "needs signing in when the server turns its header away" do
      stub_mcp_server(url, token: "secret")
      connector = Connector.create!(name: "Test", url:, auth: "header", header_value: "Bearer wrong")
      expect(connector.refresh).to be(false)
      expect(connector).to be_needs_sign_in
      expect(connector.error).to eq("Test needs signing in.")
    end

    it "fails, saying why, when the server can't be reached" do
      stub_request(:any, url).to_raise(Errno::ECONNREFUSED)
      connector = Connector.create!(name: "Test", url:, auth: "none")
      expect(connector.refresh).to be(false)
      expect(connector).to be_failed
      expect(connector.error).to start_with("Couldn't reach Test:")
    end

    it "keeps a tool the server stops listing, marked missing, with its policy" do
      connector = Connector.create!(name: "Test", url:, auth: "none", tools: [{"name" => "gone"}], tool_policies: {"gone" => "allow"})
      stub_mcp_server(url)
      connector.refresh
      expect(connector.tool_list.last).to eq("name" => "gone", "missing" => true)
      expect(connector.policy("gone")).to eq("allow")
      expect(connector.enabled_tools).to be_empty
    end
  end

  describe "policies" do
    let(:connector) do
      Connector.create!(name: "Test", url:, auth: "none", tools: [
        {"name" => "read", "annotations" => {"readOnlyHint" => true}}, {"name" => "write"}
      ])
    end

    it "sets a tool's, ignoring tools it doesn't have and policies there aren't" do
      connector.set_policies!("write" => "ask", "nope" => "allow", "read" => "sometimes")
      expect(connector.tool_policies).to eq("write" => "ask")
      expect(connector.enabled_tools.map { it["name"] }).to eq(["write"])
    end

    it "sets every read-only tool's at once" do
      connector.set_read_policies!("allow")
      expect(connector.tool_policies).to eq("read" => "allow")
    end

    it "adds up roughly what the tools that are on cost in tokens" do
      expect { connector.set_policies!("write" => "ask") }.to change { connector.enabled_tokens }.from(0).to(be > 0)
    end
  end

  describe "signing in with OAuth" do
    let(:issuer) { "https://mcp.example.test" }
    let(:connector) { Connector.create!(name: "N2", url:) }

    before do
      stub_request(:get, "#{issuer}/.well-known/oauth-protected-resource/mcp")
        .to_return(json({resource: url, authorization_servers: [issuer], scopes_supported: %w[openid email]}))
      stub_request(:get, "#{issuer}/.well-known/oauth-authorization-server")
        .to_return(json({issuer:, authorization_endpoint: "#{issuer}/authorize", token_endpoint: "#{issuer}/token",
                         registration_endpoint: "#{issuer}/register", response_types_supported: ["code"],
                         grant_types_supported: %w[authorization_code refresh_token], code_challenge_methods_supported: ["S256"],
                         token_endpoint_auth_methods_supported: ["none"], authorization_response_iss_parameter_supported: true}))
      @registration = stub_request(:post, "#{issuer}/register")
        .with { |request| JSON.parse(request.body)["redirect_uris"] == [Connector::LOOPBACK_REDIRECT] }
        .to_return(json({client_id: "overbee-client", redirect_uris: [Connector::LOOPBACK_REDIRECT], token_endpoint_auth_method: "none"}, status: 201))
    end

    def json(body, status: 200) = {status:, body: body.to_json, headers: {"Content-Type" => "application/json"}}

    def callback(authorize_url, **params)
      state = Rack::Utils.parse_query(URI(authorize_url).query)["state"]
      "#{Connector::LOOPBACK_REDIRECT}?#{{code: "the-code", state:, iss: issuer}.merge(params).to_query}"
    end

    def stub_token(access_token, grant: "authorization_code")
      stub_request(:post, "#{issuer}/token").with(body: hash_including("grant_type" => grant))
        .to_return(json({access_token:, token_type: "Bearer", expires_in: 3600, refresh_token: "refresh-1"}))
    end

    it "registers overbee with the loopback redirect, and gives the URL to sign in at" do
      authorize_url = connector.sign_in_url

      expect(@registration).to have_been_requested
      query = Rack::Utils.parse_query(URI(authorize_url).query)
      expect(authorize_url).to start_with("#{issuer}/authorize?")
      expect(query).to include("client_id" => "overbee-client", "redirect_uri" => Connector::LOOPBACK_REDIRECT,
        "code_challenge_method" => "S256", "resource" => url, "scope" => "openid email")
      expect(JSON.parse(connector.reload.oauth_pending).keys).to eq([query["state"]])
      expect(connector.oauth_client).to include("overbee-client")
    end

    it "needs signing in before it's signed in" do
      stub_mcp_server(url, token: "access-1")
      expect(connector.refresh).to be(false)
      expect(connector.reload).to be_needs_sign_in
      expect(connector.error).to eq("N2 needs signing in.")
    end

    it "finishes from the pasted address, keeping the tokens, encrypted, and lists the tools with them" do
      authorize_url = connector.sign_in_url
      token = stub_token("access-1")
      stub_mcp_server(url, token: "access-1")

      expect(connector.finish_sign_in!(callback(authorize_url))).to be(true)

      expect(token.with(body: hash_including("code" => "the-code", "client_id" => "overbee-client", "redirect_uri" => Connector::LOOPBACK_REDIRECT))).to have_been_requested
      expect(connector.reload).to be_connected
      expect(connector).to be_signed_in
      expect(connector.tool_list.size).to eq(4)
      expect(connector.oauth_pending).to be_nil
      raw = Connector.connection.select_value("SELECT oauth_tokens FROM connectors WHERE id = #{connector.id}")
      expect(raw).not_to include("access-1")
    end

    it "refuses an address whose state it didn't give out, or with no code" do
      connector.sign_in_url
      wrong = "#{Connector::LOOPBACK_REDIRECT}?code=x&state=forged&iss=#{CGI.escape(issuer)}"
      expect { connector.finish_sign_in!(wrong) }.to raise_error(Connector::OauthStorage::Error, /matches no pending authorization/)
      expect { connector.finish_sign_in!("https://example.com/") }.to raise_error(Connector::OauthStorage::Error, /no code/)
    end

    it "refreshes an access token the server turns away, and needs signing in once the refresh token's refused" do
      authorize_url = connector.sign_in_url
      stub_token("access-1")
      stub_mcp_server(url, token: "access-1")
      connector.finish_sign_in!(callback(authorize_url))

      stub_mcp_server(url, token: "access-2")
      refresh = stub_token("access-2", grant: "refresh_token")
      expect(connector.refresh).to be(true)
      expect(refresh).to have_been_requested
      expect(JSON.parse(connector.reload.oauth_tokens)["access_token"]).to eq("access-2")

      stub_mcp_server(url, token: "access-3")
      stub_request(:post, "#{issuer}/token").with(body: hash_including("grant_type" => "refresh_token"))
        .to_return(json({error: "invalid_grant"}, status: 400))
      expect(connector.refresh).to be(false)
      expect(connector.reload).to be_needs_sign_in
    end

    it "forgets its tokens and registration when its URL changes, so they're never sent to another server" do
      connector.sign_in_url
      connector.update!(oauth_tokens: {access_token: "x"}.to_json)
      connector.update!(url: "https://elsewhere.example.test/mcp")
      expect(connector.reload.slice(:oauth_tokens, :oauth_client, :oauth_pending, :status)).to eq(
        "oauth_tokens" => nil, "oauth_client" => nil, "oauth_pending" => nil, "status" => "new"
      )
    end
  end
end
