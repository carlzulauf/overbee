require "rails_helper"

RSpec.describe Markdown do
  it "renders GitHub's Markdown" do
    html = Nokogiri::HTML5.fragment(described_class.to_html("# Title\n\n**bold** ~~gone~~\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n- [x] done"))
    expect(html.at_css("h1").text).to eq("Title")
    expect(html.at_css("h1")["id"]).to be_nil
    expect(html.at_css("strong").text).to eq("bold")
    expect(html.at_css("del").text).to eq("gone")
    expect(html.css("td").map(&:text)).to eq(%w(1 2))
    expect(html.at_css("li input[type=checkbox]")["checked"]).not_to be_nil
  end

  it "escapes raw HTML, and drops unsafe links" do
    html = described_class.to_html(%(<b>hi</b> <script>alert(1)</script> [x](javascript:alert(1)) <img src=x onerror=alert(1)>))
    fragment = Nokogiri::HTML5.fragment(html)
    expect(fragment.css("b, script, img")).to be_empty
    expect(fragment.text).to include("<b>hi</b>", "<script>alert(1)</script>")
    expect(fragment.at_css("a")["href"]).to be_blank
  end

  it "links to images rather than loading them" do
    fragment = Nokogiri::HTML5.fragment(described_class.to_html("![a cat](https://example.com/cat.png?q=secret) ![](javascript:x)"))
    expect(fragment.css("img")).to be_empty
    expect(fragment.css("a").map(&:to_h)).to eq([
      { "href" => "https://example.com/cat.png?q=secret", "target" => "_blank", "rel" => "noopener noreferrer" },
    ])
    expect(fragment.text.strip).to eq("a cat image")
  end

  it "opens links in a new tab" do
    link = Nokogiri::HTML5.fragment(described_class.to_html("https://example.com")).at_css("a")
    expect(link.to_h).to include("href" => "https://example.com", "target" => "_blank", "rel" => "noopener noreferrer")
  end

  it "highlights code blocks with Rouge, in the language they name, or plain" do
    fragment = Nokogiri::HTML5.fragment(described_class.to_html("```ruby\nputs \"<b>\"\n```\n\n```\nplain <i>\n```"))
    ruby, plain = fragment.css("pre.highlight")
    expect(ruby.at_css("span.nb").text).to eq("puts")
    expect(ruby.text).to eq(%(puts "<b>"\n))
    expect(plain.css("span")).to be_empty
    expect(plain.text).to eq("plain <i>\n")
  end

  it "is empty for nothing" do
    expect(described_class.to_html(nil)).to eq("")
  end
end
