# An MCP server rbbot connects to, over streamable HTTP, whose tools are
# offered to the models in the chats that have it (see Rbbot::ConnectorTool).
# The word is claude.ai's, so it's what the page says. See doc/ongoing/mcp.md.
#
# It signs in with nothing, a header (such as monday's
# `Authorization: Bearer <token>`), or OAuth, which overbee does itself, with
# the mcp gem's provider over the record's encrypted columns (see
# Connector::OauthStorage). A server that takes only loopback redirect URIs,
# as N2's does, sends the browser to http://127.0.0.1:53682/... once I've
# signed in, where nothing listens, and I paste the address it shows back
# into the connector's page (#finish_sign_in!).
#
# Its tools are listed from the server (#refresh) and kept, each with a
# policy: off, ask or allow. New tools start off, as new models do. One the
# server no longer lists is kept, marked missing, with its policy, in case it
# comes back. A chat's connector tools are built from the stored list, so a
# reply doesn't connect until a tool's called.
class Connector < ApplicationRecord
  AUTHS = {"oauth" => "OAuth", "header" => "A header", "none" => "Nothing"}
  POLICIES = %w[off ask allow]
  STATUSES = %w[new connected needs_sign_in failed]
  # Where an OAuth server sends the browser once I've signed in. Nothing
  # listens there: I paste the address back into the page.
  LOOPBACK_REDIRECT = "http://127.0.0.1:53682/mcp/oauth/callback"

  encrypts :header_value, :oauth_client, :oauth_tokens, :oauth_pending

  normalizes :name, with: ->(name) { name.strip }
  normalizes :url, with: ->(url) { url.strip }
  normalizes :header_name, with: ->(name) { name.strip.presence }
  normalizes :header_value, with: ->(value) { value.strip.presence }

  validates :name, presence: true, uniqueness: {case_sensitive: false}, length: {maximum: 63}
  validates :slug, presence: true, uniqueness: true, format: {with: /\A[a-z0-9_]{1,20}\z/}
  validates :url, presence: true, length: {maximum: 255}, format: {with: %r{\Ahttps?://[^\s/]+(/\S*)?\z}, message: "is an http:// or https:// URL"}
  validates :auth, inclusion: {in: AUTHS.keys}
  validates :header_name, presence: true, format: {with: /\A[A-Za-z0-9-]+\z/, allow_blank: true}, if: :header?
  validates :header_value, presence: true, if: :header?
  validates :status, inclusion: {in: STATUSES}

  before_validation :fill_in_defaults
  # Tokens and a client registration are never sent to another server
  after_update :forget_sign_in, if: :saved_change_to_url?

  scope :ordered, -> { order(Arel.sql("lower(connectors.name)")) }

  def to_param = id.to_s

  def oauth? = auth == "oauth"
  def header? = auth == "header"
  def connected? = status == "connected"
  def needs_sign_in? = status == "needs_sign_in"
  def failed? = status == "failed"
  def auth_name = AUTHS[auth]

  def signed_in? = oauth? && oauth_tokens.present?

  # The server's tools, as it listed them, with their policies: each a Hash
  # with "name", "title", "description", "inputSchema", "annotations", and
  # "missing" once the server stops listing it
  def tool_list = Array(tools)

  def policy(name) = tool_policies.to_h.fetch(name.to_s, "off")

  # The tools offered to chats: those not off, nor missing
  def enabled_tools
    tool_list.select { |tool| !tool["missing"] && policy(tool["name"]) != "off" }
  end

  def read_only?(tool) = tool.dig("annotations", "readOnlyHint") == true

  def set_policies!(policies)
    policies = policies.to_h.transform_keys(&:to_s).select { |name, policy| POLICIES.include?(policy) && tool_list.any? { it["name"] == name } }
    update!(tool_policies: tool_policies.to_h.merge(policies))
  end

  # Every read-only tool (readOnlyHint) at once
  def set_read_policies!(policy)
    set_policies!(tool_list.select { read_only?(it) }.to_h { [it["name"], policy] })
  end

  # Connects, lists the tools, and keeps them, saying whether it could. A
  # server that wants signing in is needs_sign_in; one that failed keeps
  # its error.
  def refresh
    listing = ConnectorClient.open(self) { |client| client.listing }
    keep_listing(listing)
    true
  rescue ConnectorClient::SignInNeeded => e
    update!(status: "needs_sign_in", error: e.message)
    false
  rescue ConnectorClient::Error => e
    update!(status: "failed", error: e.message)
    false
  end

  # The server's name, version and instructions, and its tools, new ones off
  # and gone ones missing
  def keep_listing(listing)
    listed = listing.tools.index_by { it["name"] }
    kept = tool_list.reject { listed.key?(it["name"]) }.map { it.merge("missing" => true) }
    update!(status: "connected", error: nil, server_info: listing.server_info, instructions: listing.instructions,
      tools: listing.tools + kept, refreshed_at: Time.current)
  end

  # Starts signing in: the URL to send the browser to, where I sign in with
  # the server's authorization server, which then redirects to
  # LOOPBACK_REDIRECT with the code
  def sign_in_url
    OauthStorage.new(self).start
  end

  # Finishes signing in from the address the browser landed on, its query
  # carrying the code, the state and the issuer, then lists the tools
  def finish_sign_in!(callback_url)
    OauthStorage.new(self).finish(callback_url)
    refresh
  end

  def sign_out!
    update!(oauth_tokens: nil, oauth_pending: nil, status: "needs_sign_in", error: nil)
  end

  # The server's name and version, as initialize gave them
  def server_label
    info = server_info.to_h
    [info["title"].presence || info["name"], info["version"]].compact.join(" ").presence
  end

  # Roughly what its enabled tools' schemas add to every request, in tokens
  def enabled_tokens = enabled_tools.sum { tool_tokens(it) }

  def tool_tokens(tool)
    Rbbot::SystemPrompt.tokens(tool.slice("name", "description", "inputSchema").to_json.size)
  end

  private

  # A header's name, Authorization, and the slug, from the name: N2 is n2,
  # "Monday Work" is monday_work
  def fill_in_defaults
    self.header_name ||= "Authorization" if header?
    return if slug.present? || name.blank?
    base = name.downcase.gsub(/[^a-z0-9]+/, "_").gsub(/\A_+|_+\z/, "").first(20).presence || "mcp"
    self.slug = [base].chain((2..).lazy.map { "#{base.first(18)}_#{it}" }).find { !Connector.where.not(id:).exists?(slug: it) }
  end

  def forget_sign_in
    update_columns(oauth_client: nil, oauth_tokens: nil, oauth_pending: nil, status: "new", error: nil)
  end
end
