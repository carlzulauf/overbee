# Where the mcp gem's OAuth provider keeps a connector's sign-in: the client
# registration, the tokens, and the pending authorizations by their state,
# each JSON in an encrypted column of the record. Each is read afresh from
# the database, since a reply's thread and a request's may both be using it,
# and written under the record's lock.
#
# It also starts and finishes signing in, as a web application does with
# the gem: the provider has no callback handler, so the flow stops once it
# has the authorization URL, keeping a pending authorization (with the PKCE
# verifier) here, and the address the browser's redirected to finishes it,
# found by its state. So only this overbee can finish a sign-in it started.
class Connector::OauthStorage
  class Error < StandardError; end

  CLIENT_METADATA = {
    client_name: "overbee",
    redirect_uris: [Connector::LOOPBACK_REDIRECT],
    grant_types: %w[authorization_code refresh_token],
    response_types: %w[code],
    token_endpoint_auth_method: "none"
  }.freeze

  def initialize(connector)
    @connector_id = connector.id
  end

  # The provider for MCP::Client::HTTP. A 401 it can't refresh past starts
  # a sign-in, which raises Flow::AuthorizationPendingError, as there's
  # nobody to send to the URL in the middle of a reply.
  def provider(redirect_handler: ->(_url) {})
    MCP::Client::OAuth::Provider.new(client_metadata: CLIENT_METADATA, redirect_uri: Connector::LOOPBACK_REDIRECT,
      redirect_handler:, storage: self)
  end

  # The server's URL as the gem binds tokens to it
  def server_url = MCP::Client::OAuth::Discovery.canonicalize_url(connector.url)

  # Starts signing in: discovers the authorization server, registers
  # overbee with it if it hasn't, and returns the URL to send the browser to
  def start
    flow = MCP::Client::OAuth::Flow.new(provider: provider)
    flow.run!(server_url:)
    flow.authorization_url.to_s
  rescue MCP::Client::OAuth::Flow::AuthorizationError, ArgumentError, Faraday::Error => e
    raise Error, "Couldn't start signing in: #{e.message}"
  end

  # Finishes signing in from the address the browser was redirected to, or
  # just its query
  def finish(callback_url)
    params = callback_params(callback_url)
    raise Error, "That address has no code or error in it. Paste the whole address the browser shows." unless params["code"] || params["error"]
    MCP::Client::OAuth::Flow.new(provider: provider).finish!(server_url:, callback_params: params)
  rescue MCP::Client::OAuth::Flow::AuthorizationError, ArgumentError, Faraday::Error => e
    raise Error, "Couldn't sign in: #{e.message}"
  end

  # The gem's storage

  def tokens = read(:oauth_tokens)
  def save_tokens(tokens) = write(oauth_tokens: tokens)
  def client_information = read(:oauth_client)
  def save_client_information(info) = write(oauth_client: info)

  def save_pending_authorization(state, pending)
    change(:oauth_pending) { |all| live(all).merge(state => pending) }
  end

  def pending_authorization(state) = read(:oauth_pending).to_h[state]

  # Removes the pending authorization and returns it, in one step, so of two
  # callbacks with the same state only one gets it
  def delete_pending_authorization(state)
    found = nil
    change(:oauth_pending) do |all|
      found = all.to_h[state]
      all.to_h.except(state)
    end
    found
  end

  def inspect = "#<#{self.class.name} connector=#{@connector_id}>"

  private

  def connector = Connector.find(@connector_id)

  def read(column)
    value = Connector.where(id: @connector_id).first&.public_send(column)
    value.present? ? JSON.parse(value) : nil
  end

  def write(**columns)
    record = connector
    record.with_lock do
      columns.each { |column, value| record.public_send(:"#{column}=", value.nil? ? nil : JSON.generate(value)) }
      record.save!(validate: false)
    end
  end

  def change(column)
    record = connector
    record.with_lock do
      current = record.public_send(column).presence&.then { JSON.parse(it) }
      updated = yield(current)
      record.public_send(:"#{column}=", updated.presence && JSON.generate(updated))
      record.save!(validate: false)
    end
  end

  # Those not past the gem's age, which it would refuse anyway
  def live(all)
    oldest = Time.now.to_i - MCP::Client::OAuth::Provider::DEFAULT_PENDING_AUTHORIZATION_MAX_AGE
    all.to_h.select { |_state, pending| pending["created_at"].to_i >= oldest }
  end

  def callback_params(callback_url)
    text = callback_url.to_s.strip
    query = text.include?("?") ? text.split("?", 2).last : text
    URI.decode_www_form(query.split("#").first.to_s).to_h
  rescue ArgumentError
    {}
  end
end
