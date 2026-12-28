require "cgi/escape"

# Searching the web for the web_search tool, with the providers set up in
# Settings (see SearchProvider), for every chat. The default, chosen there,
# searches first: SearXNG unless Brave's chosen and has its key. The other,
# when it's set up too, is tried when the default fails or finds nothing.
# With neither ready, there's no searching, and the tool isn't offered. The
# desktop app's overbee has a SearXNG of its own, without setting up (see
# built_in_searxng_url), which a URL saved in Settings takes the place of.
module WebSearch
  DEFAULTS = %w[searxng brave]

  Result = Data.define(:title, :url, :snippet, :age)
  Results = Data.define(:provider, :results)

  class Error < StandardError; end

  # Brave said the API key's wrong, or isn't allowed this
  class KeyRejected < Error; end

  def self.default = Setting.get(:web_search_default).presence_in(DEFAULTS) || "searxng"

  def self.default=(kind)
    raise ArgumentError, "unknown web search default #{kind.inspect}" unless DEFAULTS.include?(kind)
    Setting.set(:web_search_default, kind)
  end

  # SearXNG's URL when none's saved in Settings: the desktop app's, which
  # the native environment looks for on this machine, or OVERBEE_SEARXNG_URL
  def self.built_in_searxng_url = Rails.configuration.x.searxng_url.presence

  # The clients set up, the default's first
  def self.configured
    providers = SearchProvider.where(kind: DEFAULTS).index_by(&:kind)
    clients = {
      "searxng" => providers["searxng"]&.client || (Searxng.new(built_in_searxng_url) if built_in_searxng_url),
      "brave" => providers["brave"]&.client
    }
    order = (default == "brave") ? %w[brave searxng] : %w[searxng brave]
    order.filter_map { clients[it] }
  end

  # Those set up that are ready to search: Brave with its key, and
  # SearXNG when it's answering
  def self.providers = configured.select(&:available?)

  def self.available? = providers.any?

  # The first provider's results, or the next's when it fails or finds
  # nothing. Each search is kept for ten minutes, to spare Brave's quota.
  def self.search(query, count: 8, freshness: nil, page: 1)
    providers = self.providers
    raise Error, "web search isn't set up: add a SearXNG URL or a Brave API key in Settings" if providers.empty?

    errors = []
    found = nil
    providers.each do |provider|
      results = Rails.cache.fetch(["web_search", provider.name, query, count, freshness, page], expires_in: 10.minutes) do
        provider.search(query, count:, freshness:, page:)
      end
      found ||= Results.new(provider: provider.name, results:)
      return Results.new(provider: provider.name, results:) if results.any?
    rescue Error => e
      errors << "#{provider.name}: #{e.message}"
    end
    found || raise(Error, errors.join("; "))
  end

  # What Settings says of it, a sentence
  def self.status
    configured = self.configured
    keyless = " Brave is the default, but has no API key." if default == "brave" && configured.none? { it.name == "Brave" }
    return "web_search is hidden from chats: add a SearXNG URL or a Brave API key." if configured.empty?
    ready = configured.select(&:available?)
    return "web_search is hidden from chats: #{configured.map(&:name).to_sentence} isn't answering.#{keyless}" if ready.empty?
    first, *rest = ready.map(&:name)
    fallback = ", then #{rest.to_sentence} when #{first} fails or finds nothing" if rest.any?
    down = configured.reject(&:available?).map(&:name)
    unanswered = " #{down.to_sentence} isn't answering." if down.any?
    "web_search searches with #{first}#{fallback}.#{unanswered}#{keyless}"
  end

  # A snippet's HTML, as Brave marks matches with <strong>, as plain text
  def self.plain(html)
    CGI.unescapeHTML(html.to_s.gsub(/<[^>]*>/, "")).squish
  end
end
