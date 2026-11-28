require "rails_helper"

RSpec.describe TrustedMediaHost do
  it "takes a URL or a wildcard as its domain" do
    expect(described_class.create!(domain: " https://Media.Example.com:8080/a.png?x ").domain).to eq("media.example.com")
    expect(described_class.create!(domain: "*.giphy.com").domain).to eq("giphy.com")
  end

  it "wants a domain, with a dot, once" do
    described_class.create!(domain: "example.com")
    expect(described_class.new(domain: "example.com")).not_to be_valid
    expect(described_class.new(domain: "nax")).not_to be_valid
    expect(described_class.new(domain: "192.168.1.1")).not_to be_valid
    expect(described_class.new(domain: "")).not_to be_valid
  end

  it "adds the defaults, again safely" do
    2.times { described_class.add_defaults }
    expect(described_class.pluck(:domain)).to match_array(described_class::DEFAULTS)
    expect(described_class.trust.trusted?("https://media.giphy.com/a.gif")).to be(true)
  end
end
