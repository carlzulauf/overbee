require "rails_helper"

RSpec.describe WebSearch do
  let(:brave_url) { %r{\Ahttps://api\.search\.brave\.com/res/v1/web/search} }
  let(:searxng) { "http://searx.test" }

  def brave_answers(results, status: 200)
    stub_request(:get, brave_url).to_return(status:, body: {web: {results:}}.to_json, headers: {"Content-Type" => "application/json"})
  end

  def searxng_answers(results, healthy: true)
    stub_request(:get, "#{searxng}/healthz").to_return(status: healthy ? 200 : 502, body: "OK")
    stub_request(:get, %r{\A#{searxng}/search}).to_return(status: 200, body: {results:}.to_json)
  end

  def add_brave(key = "BSA-key-1234")
    brave_answers([])
    SearchProvider.create!(kind: "brave", api_key: key)
  end

  def add_searxng = SearchProvider.create!(kind: "searxng", base_url: "#{searxng}/")

  before do
    WebSearch::Searxng.forget_health
    stub_const("WebSearch::Brave::SPACING", 0)
  end

  describe "which provider searches" do
    it "is none, without a provider set up" do
      expect(described_class.providers).to be_empty
      expect(described_class).not_to be_available
      expect(described_class.status).to eq("web_search is hidden from chats: add a SearXNG URL or a Brave API key.")
      expect { described_class.search("x") }.to raise_error(WebSearch::Error, /isn't set up/)
    end

    it "is SearXNG by default, with Brave behind it" do
      add_brave
      add_searxng
      searxng_answers([])
      expect(described_class.default).to eq("searxng")
      expect(described_class.providers.map(&:name)).to eq(%w[SearXNG Brave])
      expect(described_class.status).to eq("web_search searches with SearXNG, then Brave when SearXNG fails or finds nothing.")
    end

    it "is Brave only once it's chosen as the default and has its key" do
      add_searxng
      searxng_answers([])
      described_class.default = "brave"
      expect(described_class.providers.map(&:name)).to eq(%w[SearXNG])
      expect(described_class.status).to eq("web_search searches with SearXNG. Brave is the default, but has no API key.")

      add_brave
      expect(described_class.providers.map(&:name)).to eq(%w[Brave SearXNG])
    end

    it "leaves out a SearXNG that isn't answering, hiding the tool when it's the only one" do
      add_searxng
      searxng_answers([], healthy: false)
      expect(described_class).not_to be_available
      expect(described_class.status).to eq("web_search is hidden from chats: SearXNG isn't answering.")
    end

    it "checks SearXNG's health at most once a minute" do
      add_searxng
      searxng_answers([])
      3.times { described_class.available? }
      expect(a_request(:get, "#{searxng}/healthz")).to have_been_made.once
    end

    context "with a SearXNG built in, as the desktop app's overbee has" do
      around do |example|
        Rails.configuration.x.searxng_url = "http://local.test:8888"
        example.run
      ensure
        Rails.configuration.x.searxng_url = nil
      end

      it "searches with it without setting up, until one's saved in Settings" do
        stub_request(:get, "http://local.test:8888/healthz").to_return(body: "OK")
        expect(described_class.providers.map { [it.name, it.base_url] }).to eq([["SearXNG", "http://local.test:8888"]])
        expect(described_class.status).to eq("web_search searches with SearXNG.")

        add_searxng
        searxng_answers([])
        expect(described_class.providers.map(&:base_url)).to eq(["http://searx.test"])
      end

      it "hides the tool while it isn't running" do
        stub_request(:get, "http://local.test:8888/healthz").to_raise(Errno::ECONNREFUSED)
        expect(described_class).not_to be_available
        expect(described_class.status).to eq("web_search is hidden from chats: SearXNG isn't answering.")
      end
    end

    it "refuses an unknown default" do
      expect { described_class.default = "google" }.to raise_error(ArgumentError)
    end
  end

  describe ".search" do
    it "tries the next provider when the first fails or finds nothing" do
      add_brave
      add_searxng
      searxng_answers([])
      brave_answers([{title: "Overbee <strong>docs</strong>", url: "https://o.test", description: "It&#39;s <strong>here</strong>", age: "2 days ago",
                      extra_snippets: ["More."]}])
      found = described_class.search("overbee")
      expect(found.provider).to eq("Brave")
      expect(found.results).to eq([WebSearch::Result.new(title: "Overbee docs", url: "https://o.test", snippet: "It's here … More.", age: "2 days ago")])

      stub_request(:get, %r{\A#{searxng}/search}).to_return(status: 500)
      expect(described_class.search("overbee 2").provider).to eq("Brave")
    end

    it "says what each provider said when they all fail" do
      add_brave
      add_searxng
      searxng_answers([])
      stub_request(:get, %r{\A#{searxng}/search}).to_return(status: 403)
      brave_answers([], status: 429)
      expect { described_class.search("x") }.to raise_error(WebSearch::Error,
        "SearXNG: SearXNG at http://searx.test refused JSON: add json to search.formats in its settings.yml; Brave: Brave's rate limit or monthly quota was reached (429)")
    end

    it "returns the first provider's empty results when none finds anything" do
      add_searxng
      searxng_answers([])
      expect(described_class.search("nothing")).to eq(WebSearch::Results.new(provider: "SearXNG", results: []))
    end
  end

  describe WebSearch::Brave do
    it "sends the key, count, page and freshness as Brave takes them" do
      request = brave_answers([]).with(query: {q: "ruby 4", count: "5", offset: "1", freshness: "pw"},
        headers: {"X-Subscription-Token" => "k", "Accept" => "application/json"})
      described_class.new("k").search("ruby 4", count: 5, page: 2, freshness: "week")
      expect(request).to have_been_made
    end

    it "says when the key's turned away" do
      stub_request(:get, brave_url).to_return(status: 401, body: {error: {code: "SUBSCRIPTION_TOKEN_INVALID", detail: "The provided subscription token is invalid."}}.to_json)
      expect { described_class.new("bad").search("x") }
        .to raise_error(WebSearch::KeyRejected, "Brave turned the API key away (401: The provided subscription token is invalid.)")
    end
  end

  describe WebSearch::Searxng do
    it "asks for JSON, with the page and time range, and keeps count results, once each" do
      stub_request(:get, "#{searxng}/search").with(query: {q: "nix", format: "json", pageno: "2", time_range: "month"})
        .to_return(body: {results: [
          {title: "A", url: "https://a.test", content: "a &amp; b", publishedDate: "2026-12-01T10:00:00"},
          {title: "A again", url: "https://a.test", content: "dup"},
          {title: "B", url: "https://b.test", content: nil}, {title: "C", url: "https://c.test"}
        ]}.to_json)
      results = described_class.new(searxng).search("nix", count: 2, page: 2, freshness: "month")
      expect(results).to eq([WebSearch::Result.new(title: "A", url: "https://a.test", snippet: "a & b", age: "2026-12-01"),
        WebSearch::Result.new(title: "B", url: "https://b.test", snippet: "", age: nil)])
    end
  end

  describe SearchProvider do
    it "keeps Brave's key encrypted, showing only its end, once Brave accepts it" do
      provider = add_brave("  BSA-secret-9z8y ")
      expect(provider.reload.api_key).to eq("BSA-secret-9z8y")
      expect(provider.key_hint).to eq("…9z8y")
      expect(SearchProvider.connection.select_value("SELECT api_key FROM search_providers")).not_to include("secret")
    end

    it "doesn't save a key Brave turns away, but does one it couldn't check" do
      stub_request(:get, brave_url).to_return(status: 401, body: "{}")
      provider = SearchProvider.new(kind: "brave", api_key: "wrong")
      expect(provider).not_to be_valid
      expect(provider.errors.full_messages).to eq(["Brave turned the API key away (401)"])

      stub_request(:get, brave_url).to_return(status: 503, body: "")
      expect(SearchProvider.new(kind: "brave", api_key: "maybe")).to be_valid
    end

    it "needs SearXNG's URL to be http(s)" do
      provider = SearchProvider.new(kind: "searxng", base_url: "searx.local")
      expect(provider).not_to be_valid
      expect(provider.errors[:base_url]).to eq(["must be an http(s) URL"])
    end

    it "needs all of SearXNG's URL to be one, not only its start" do
      expect(SearchProvider.new(kind: "searxng", base_url: "https://searx.local/search")).to be_valid
      provider = SearchProvider.new(kind: "searxng", base_url: "https://searx.local/a b")
      expect(provider).not_to be_valid
      expect(provider.errors[:base_url]).to eq(["must be an http(s) URL"])
    end
  end
end
