require "rails_helper"

RSpec.describe Markdown::Links do
  let(:trust) { Markdown::Trust.new(domains: %w[example.com]) }

  def render(text) = Nokogiri::HTML5.fragment(Markdown.to_html(text, trust:))

  describe ".label" do
    it "is the URL without its scheme" do
      expect(described_class.label("https://example.com/a?b=1#c")).to eq("example.com/a?b=1#c")
      expect(described_class.label("HTTP://example.com")).to eq("example.com")
    end

    it "keeps one of 80 characters whole, and shortens a longer one to 80, keeping its start and its last 20" do
      url = "https://example.com/#{"a" * 68}"
      expect(described_class.label(url).length).to eq(80)
      expect(described_class.label(url)).to eq(url.delete_prefix("https://"))

      long = "https://example.com/docs/#{"x" * 50}/the-last-twenty-chrs"
      label = described_class.label(long)
      expect(label.length).to eq(80)
      expect(label).to start_with("example.com/docs/")
      expect(label).to end_with("...the-last-twenty-chrs")
    end

    it "keeps a long host whole, with the last 20" do
      host = "#{"sub." * 20}example.com"
      label = described_class.label("https://#{host}/#{"p" * 40}/the-last-twenty-chrs")
      expect(label).to eq("#{host}...the-last-twenty-chrs")
    end
  end

  it "labels the model's bare URLs, and badges those to http" do
    long = "https://example.com/docs/#{"x" * 70}/end-of-the-long-url"
    fragment = render("See #{long} and http://example.com/plain, <https://example.com/b>, or [the docs](http://example.com/docs).")
    links = fragment.css("a")
    expect(links.map(&:text)).to eq(["example.com/docs/#{"x" * 40}.../end-of-the-long-url", "example.com/plain", "example.com/b", "the docs"])
    expect(links.map { it["href"] }).to eq([long, "http://example.com/plain", "https://example.com/b", "http://example.com/docs"])
    expect(links.first["title"]).to eq(long)
    expect(links.map { it.next_element&.matches?(".insecure-badge") || false }).to eq([false, true, false, true])
    expect(fragment.at_css(".insecure-badge").text).to eq("insecure")
  end

  it "leaves images' links, code and other links be" do
    fragment = render("![a](http://example.com/a.png) `http://example.com/code` [x](mailto:a@example.com)")
    expect(fragment.css(".insecure-badge")).to be_empty
    expect(fragment.at_css("code").text).to eq("http://example.com/code")
  end

  describe ".linkify" do
    it "escapes text and links its URLs, without the punctuation around them" do
      html = described_class.linkify(%(<b>Go</b> to https://example.com/a_(b). Or (http://example.com/x?y=1&z=2)!))
      expect(html).to be_html_safe
      fragment = Nokogiri::HTML5.fragment(html)
      expect(fragment.css("b")).to be_empty
      expect(fragment.text).to eq("<b>Go</b> to example.com/a_(b). Or (example.com/x?y=1&z=2insecure)!")
      expect(fragment.css("a").map { it["href"] }).to eq(["https://example.com/a_(b)", "http://example.com/x?y=1&z=2"])
      expect(fragment.css("a").map { it["target"] }).to eq(%w[_blank _blank])
      expect(fragment.css(".insecure-badge").size).to eq(1)
    end

    it "leaves a scheme alone and other schemes be" do
      expect(described_class.linkify("http:// ftp://example.com")).to eq("http:// ftp://example.com")
    end
  end
end
