require "rails_helper"

RSpec.describe Markdown::Trust do
  let(:trust) { described_class.new(domains: %w[mrks.io wikimedia.org]) }

  it "trusts the domains and their subdomains" do
    expect(trust.trusted?("https://mrks.io/a.png")).to be(true)
    expect(trust.trusted?("https://upload.wikimedia.org/a.png")).to be(true)
    expect(trust.trusted?("https://MRKS.IO./a.png")).to be(true)
    expect(trust.trusted?("https://mrks.io.evil.test/a.png")).to be(false)
    expect(trust.trusted?("https://notmrks.io/a.png")).to be(false)
    expect(trust.trusted?("https://trusted@evil.test/a.png")).to be(false)
  end

  it "trusts the tailnet's and the local network's: no dot, or .local" do
    expect(trust.trusted?("http://nax:3336/a.png")).to be(true)
    expect(trust.trusted?("http://localhost/a.png")).to be(true)
    expect(trust.trusted?("http://printer.local/a.png")).to be(true)
  end

  it "never trusts an address, or a host a browser would read otherwise" do
    expect(trust.trusted?("http://3232235777/a.png")).to be(false)
    expect(trust.trusted?("http://0x7f000001/a.png")).to be(false)
    expect(trust.trusted?("http://192.168.1.1/a.png")).to be(false)
    expect(trust.trusted?("http://[2001:db8::1]/a.png")).to be(false)
    expect(trust.trusted?("https://evil%2Etest/a.png")).to be(false)
    expect(trust.trusted?("javascript:alert(1)")).to be(false)
    expect(trust.trusted?("a.png")).to be(false)
  end
end
