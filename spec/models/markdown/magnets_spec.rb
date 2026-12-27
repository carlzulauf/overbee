require "rails_helper"

RSpec.describe Markdown::Magnets do
  let(:trust) { Markdown::Trust.new(domains: %w[example.com]) }
  let(:uri) { "magnet:?xt=urn:btih:6fd60b0f5bf1aecabcbb22538e92474de313ea52&dn=Top+Spin" }

  def render(text) = Nokogiri::HTML5.fragment(Markdown.to_html(text, trust:))

  it "keeps a magnet link, not opened in a tab, with nothing added after it" do
    fragment = render("| Game | Link |\n|---|---|\n| Top Spin | [magnet](#{uri}) |")
    link = fragment.at_css("a")
    expect(link["href"]).to eq(uri)
    expect(link.text).to eq("magnet")
    expect(link["title"]).to eq(uri)
    expect(link["target"]).to be_nil
    expect(link["data-magnet"]).to be_nil
    expect(link.next_sibling).to be_nil
  end

  it "links a magnet URI written as code, shortened" do
    long = "#{uri}&tr=#{"x" * 100}"
    fragment = render("- **Magnet:** `#{long}`")
    link = fragment.at_css("a")
    expect(link["href"]).to eq(long)
    expect(link.at_css("code").text).to eq(long.truncate(80))
    expect(link["title"]).to eq(long)
  end

  it "leaves other code, code blocks and unknown schemes be" do
    fragment = render("`magnet: not a uri` [x](javascript:alert(1))\n\n```\n#{uri}\n```")
    expect(fragment.css("a[href]")).to be_empty
  end
end
