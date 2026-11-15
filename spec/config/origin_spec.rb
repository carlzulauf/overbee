require "rails_helper"

RSpec.describe "Overbee.origin_for" do
  def origin_for(url)
    Overbee.origin_for(Rack::Request.new(Rack::MockRequest.env_for(url)))
  end

  it "keeps a configured origin and falls back to the first for others" do
    expect(origin_for("http://overbee.test/")).to eq("http://overbee.test")
    expect(origin_for("http://evil.test/")).to eq("http://overbee.test")
  end

  context "with machine names, as in development" do
    before { stub_const("OVERBEE", OVERBEE.merge(urls: ["http://localhost:3335"], machine_names: true)) }

    it "keeps a localhost url reached by a dotless name" do
      expect(origin_for("http://frix:3335/")).to eq("http://frix:3335")
      expect(origin_for("http://nax:3335/")).to eq("http://nax:3335")
    end

    it "falls back for dotted names and other ports" do
      expect(origin_for("http://frix.evil.test:3335/")).to eq("http://localhost:3335")
      expect(origin_for("http://frix:3000/")).to eq("http://localhost:3335")
    end
  end
end
