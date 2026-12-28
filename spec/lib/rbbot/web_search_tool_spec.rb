require "rails_helper"

RSpec.describe Rbbot::Tools::WebSearch do
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory: Dir.home) }
  let(:brave_url) { %r{\Ahttps://api\.search\.brave\.com/res/v1/web/search} }

  def call(arguments) = Rbbot::Tools.call("web_search", arguments, context)

  def offered = Rbbot::Tools.available(context).map(&:name)

  before do
    stub_const("WebSearch::Brave::SPACING", 0)
    stub_request(:get, brave_url).to_return(body: {web: {results: []}}.to_json)
  end

  it "isn't offered until a provider's set up" do
    expect(offered).not_to include("web_search")
    SearchProvider.create!(kind: "brave", api_key: "BSA-key")
    expect(offered).to include("web_search")
  end

  context "with Brave" do
    before { SearchProvider.create!(kind: "brave", api_key: "BSA-key") }

    it "lists the results, numbered, with their URLs, ages and snippets" do
      request = stub_request(:get, brave_url).with(query: hash_including(q: "rails 8.1 release", count: "2", freshness: "pm"))
        .to_return(body: {web: {results: [
          {title: "Rails 8.1", url: "https://rubyonrails.org/8-1", description: "<strong>Rails 8.1</strong> is out", age: "October 22, 2025"},
          {title: "", url: "https://example.com/x", description: ""}
        ]}}.to_json)
      expect(call({"query" => " rails  8.1 release ", "count" => 2, "freshness" => "month"})).to eq(<<~TEXT.chomp)
        Brave's results for "rails 8.1 release":

        1. Rails 8.1
           https://rubyonrails.org/8-1
           October 22, 2025 · Rails 8.1 is out

        2. https://example.com/x
           https://example.com/x
      TEXT
      expect(request).to have_been_made
    end

    it "says when nothing's found, or the search fails" do
      expect(call({"query" => "zzqx"})).to eq(%(Brave found nothing for "zzqx". Try other words, or no freshness.))
      stub_request(:get, brave_url).to_return(status: 429, body: "")
      expect(call({"query" => "x"})).to eq("Error: the search failed: Brave: Brave's rate limit or monthly quota was reached (429).")
    end

    it "turns away a bad call" do
      expect(call({"query" => " "})).to eq("Error: give a query, what to search for.")
      expect(call({"query" => "x", "freshness" => "hour"})).to eq("Error: freshness must be one of day, week, month, year.")
      expect(call({})).to eq("Error: web_search needs query.")
    end

    it "points to fetch_text for reading a result, unless it's off" do
      tool = described_class.new
      expect(tool.description(context)).to include("`fetch_text(url)` in a execute_ruby script")
      ContextToggle.set(:extension, "fetch_text", false)
      expect(tool.description(context)).to include("Read a result with Faraday in a execute_ruby script.")
    end
  end
end
