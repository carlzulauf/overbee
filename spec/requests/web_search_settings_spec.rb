require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "web search settings", type: :request do
  let(:brave_url) { %r{\Ahttps://api\.search\.brave\.com/res/v1/web/search} }

  def section
    get "/settings"
    Nokogiri::HTML(response.body).at_css("#web-search")
  end

  before do
    WebSearch::Searxng.forget_health
    stub_const("WebSearch::Brave::SPACING", 0)
    stub_request(:get, brave_url).to_return(body: {web: {results: [{title: "Overbee", url: "https://o.test", description: "x"}]}}.to_json)
  end

  it "saves Brave's key, showing only its end, and removes it" do
    sign_in
    expect(section.text).to include("web_search is hidden from chats: add a SearXNG URL or a Brave API key.")

    put "/settings/web-search/brave", params: {api_key: "BSA-abcdef-9z8y"}
    expect(response).to redirect_to("/settings#web-search")
    expect(flash[:notice]).to eq("Brave is saved. web_search searches with Brave.")
    expect(SearchProvider.brave.api_key).to eq("BSA-abcdef-9z8y")
    html = section.to_html
    expect(html).to include("…9z8y")
    expect(html).not_to include("abcdef")

    delete "/settings/web-search/brave"
    expect(flash[:notice]).to start_with("Brave is removed.")
    expect(SearchProvider.brave).to be_nil
  end

  it "doesn't save a key Brave turns away" do
    sign_in
    stub_request(:get, brave_url).to_return(status: 401, body: "{}")
    put "/settings/web-search/brave", params: {api_key: "wrong"}
    expect(flash[:alert]).to eq("Brave turned the API key away (401)")
    expect(SearchProvider.brave).to be_nil
  end

  it "chooses the default, which Brave only is once it's chosen and has its key" do
    sign_in
    stub_request(:get, "http://searx.test/healthz").to_return(body: "OK")
    put "/settings/web-search/searxng", params: {base_url: "http://searx.test"}
    expect(flash[:notice]).to eq("SearXNG is saved. web_search searches with SearXNG.")

    patch "/settings/web-search/default", params: {id: "brave"}
    expect(flash[:notice]).to eq("Brave is the default.")
    expect(section.at_css("[aria-pressed=true]").text).to eq("Brave")
    expect(section.at_css("[data-web-search-status]").text.squish)
      .to eq("web_search searches with SearXNG. Brave is the default, but has no API key.")

    put "/settings/web-search/brave", params: {api_key: "BSA-key"}
    expect(section.at_css("[data-web-search-status]").text.squish)
      .to eq("web_search searches with Brave, then SearXNG when Brave fails or finds nothing.")
  end

  it "tries a search with each provider" do
    sign_in
    SearchProvider.create!(kind: "brave", api_key: "BSA-key")
    post "/settings/web-search/test"
    expect(flash[:notice]).to eq("Brave found 1 result (Overbee).")
  end

  it "says when it's using this machine's SearXNG, the desktop app's" do
    sign_in
    Rails.configuration.x.searxng_url = "http://127.0.0.1:8888"
    stub_request(:get, "http://127.0.0.1:8888/healthz").to_return(body: "OK")
    expect(section.at_css("[data-built-in-searxng]").text.squish)
      .to eq("Using this machine's, at http://127.0.0.1:8888, which the desktop app starts, unless you save another.")
    expect(section.at_css("[data-web-search-status]").text.squish).to eq("web_search searches with SearXNG.")
  ensure
    Rails.configuration.x.searxng_url = nil
  end

  it "requires signing in" do
    put "/settings/web-search/brave", params: {api_key: "x"}
    expect(response).to redirect_to(sign_in_url)
    expect(SearchProvider.count).to eq(0)
  end
end
