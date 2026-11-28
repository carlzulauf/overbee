require "rails_helper"

RSpec.describe Markdown::Embed do
  let(:trust) { Markdown::Trust.new(domains: ["cdn.jsdelivr.net"]) }

  def render(text, trust: self.trust, id: "message_1")
    Nokogiri::HTML5.fragment(Markdown.to_html(text, id:, trust:))
  end

  def page(frame) = Nokogiri::HTML5(frame["srcdoc"])

  it "runs an html embed block in a sandboxed frame, not the page" do
    html = render("Look:\n\n```html embed\n<canvas id=\"c\"></canvas>\n<script>draw()</script>\n```\n")
    frame = html.at_css("iframe.media-embed")
    expect(frame.to_h).to include("sandbox" => described_class::SANDBOX, "id" => "message_1_embed_0", "referrerpolicy" => "no-referrer")
    expect(frame["sandbox"]).not_to include("allow-same-origin")
    expect(page(frame).at_css("body canvas#c")).to be_present
    expect(page(frame).css("body script").map(&:text)).to eq(["draw()"])
    expect(html.css("script, pre")).to be_empty
  end

  it "leaves a plain html block as code" do
    html = render("```html\n<script>draw()</script>\n```\n")
    expect(html.at_css("pre.highlight").text).to include("<script>draw()</script>")
    expect(html.css("iframe")).to be_empty
  end

  it "runs the model's own script tags, each in a frame, even inside a paragraph" do
    html = render("Before <script>one()</script> after\n\n<script>two()</script>\n")
    frames = html.css("iframe.media-embed")
    expect(frames.map { page(it).at_css("body script").text }).to eq(["one()", "two()"])
    expect(frames.map { it["id"] }).to eq(%w[message_1_embed_0 message_1_embed_1])
    expect(html.at_css("p").text).to include("Before", "after")
    expect(html.css("p > script, body > script")).to be_empty
  end

  it "keeps the quotes in a script inside a paragraph, which CommonMark escapes" do
    frame = render(%(Inline: <script>say("hi & bye")</script>)).at_css("iframe.media-embed")
    expect(page(frame).at_css("body script").text).to eq(%(say("hi & bye")))
  end

  it "runs one by itself, limited to trusted hosts, when it loads only from them" do
    html = render(%(<script src="https://cdn.jsdelivr.net/npm/chart.js"></script>))
    frame = html.at_css("iframe.media-embed")
    expect(html.css(".media-blocked")).to be_empty
    policy = page(frame).at_css("meta[http-equiv=Content-Security-Policy]")["content"]
    connect = policy.split("; ").find { it.start_with?("connect-src") }.split
    expect(policy).to start_with("default-src 'none'")
    expect(connect).to include("data:", "blob:", "https://cdn.jsdelivr.net", "https://*.cdn.jsdelivr.net", "https://*.local")
    expect(connect).not_to include("*", "https:")
    expect(policy).not_to include("'self'")
  end

  it "waits for a click when it loads from another host, and then runs unlimited" do
    html = render(%(<script src="https://evil.example/x.js"></script>), trust: Markdown::Trust.none)
    holder = html.at_css(".media-blocked")
    expect(holder["id"]).to eq("message_1_embed_0")
    expect(holder.at_css("button").text).to eq("Run embed (loads from evil.example)")
    frame = holder.at_css("template").children.at_css("iframe.media-embed")
    expect(page(frame).at_css("meta[http-equiv=Content-Security-Policy]")).to be_nil
  end

  it "asks for relative URLs, which would be overbee's own" do
    html = render(%(<script src="/hosts/local/x.js"></script>))
    expect(html.at_css(".media-blocked button").text).to eq("Run embed (loads /hosts/local/x.js)")
  end

  it "ignores data-embed attributes the model wrote" do
    html = render(%(<span data-embed="0">hi</span> <script>one()</script>))
    expect(html.css("iframe").size).to eq(1)
    expect(html.text).to include("hi")
  end
end
