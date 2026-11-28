require "rails_helper"

RSpec.describe Markdown do
  let(:trust) { Markdown::Trust.new(domains: %w[example.com youtube.com youtu.be vimeo.com x.com twitter.com]) }

  def render(text, **options) = described_class.to_html(text, trust:, **options)

  # The images that load, rather than those held back in a template
  def loading_images(fragment) = fragment.css("img").select { it.ancestors("template").empty? }

  it "renders GitHub's Markdown" do
    html = Nokogiri::HTML5.fragment(render("# Title\n\n**bold** ~~gone~~\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n- [x] done"))
    expect(html.at_css("h1").text).to eq("Title")
    expect(html.at_css("h1")["id"]).to be_nil
    expect(html.at_css("strong").text).to eq("bold")
    expect(html.at_css("del").text).to eq("gone")
    expect(html.css("td").map(&:text)).to eq(%w[1 2])
    expect(html.at_css("li input[type=checkbox]")["checked"]).not_to be_nil
  end

  it "keeps the model's HTML, sanitized" do
    html = render(<<~MD)
      <b>hi</b> <span style="position: fixed; color: red; background: url(https://x.test/a)">red</span> <script>alert(1)</script>

      <div id="chat_1_status" class="fixed inset-0" align="center" onclick="alert(1)">centred</div>
      <form action="/x"><input type="text" name="q"><button>Go</button></form>
      <iframe src="https://evil.test/"></iframe>
      <details open><summary>More</summary>hidden</details>

      [x](javascript:alert(1)) <img src=x onerror=alert(1)>
    MD
    fragment = Nokogiri::HTML5.fragment(html)
    expect(fragment.at_css("b").text).to eq("hi")
    expect(fragment.at_css("span")["style"]).to eq("color:red;")
    expect(fragment.at_css("div").to_h).to eq("align" => "center")
    expect(fragment.at_css("details[open] summary").text).to eq("More")
    expect(fragment.css("script, form, input, button, iframe:not(.media-embed), img, [onclick], [onerror]")).to be_empty
    # The script runs in a sandboxed frame of its own (Markdown::Embed)
    expect(fragment.at_css("iframe.media-embed")["srcdoc"]).to include("<script>alert(1)</script>")
    expect(fragment.text).not_to include("alert")
    expect(fragment.at_css("a")["href"]).to be_blank
  end

  it "shows images, linked to themselves, but only from the web" do
    fragment = Nokogiri::HTML5.fragment(render("![a cat](https://example.com/cat.png \"Cat\") ![local](cat.png) ![](javascript:x)", id: "message_1"))
    image = fragment.at_css("a > img")
    expect(image.to_h).to eq(
      "src" => "https://example.com/cat.png", "alt" => "a cat", "title" => "Cat",
      "loading" => "lazy", "referrerpolicy" => "no-referrer", "id" => "message_1_media_0"
    )
    expect(image.parent.to_h).to include("href" => "https://example.com/cat.png", "target" => "_blank")
    expect(fragment.css("img").size).to eq(1)
    expect(fragment.text).to include("local")
  end

  it "plays video and audio files, and the model's own <video>, with controls and web URLs only" do
    fragment = Nokogiri::HTML5.fragment(render(<<~MD))
      ![a clip](https://example.com/clip.mp4) ![a song](https://example.com/song.mp3?dl=1)

      <video src="https://example.com/b.webm" autoplay poster="javascript:x"><source src="data:video/mp4,x"></video>
    MD
    clip, own = fragment.css("video")
    expect(clip.to_h).to include("src" => "https://example.com/clip.mp4", "title" => "a clip", "controls" => "")
    expect(fragment.at_css("audio")["src"]).to eq("https://example.com/song.mp3?dl=1")
    expect(own.to_h).to eq("src" => "https://example.com/b.webm", "controls" => "", "preload" => "metadata", "class" => "media")
    expect(own.css("source")).to be_empty
  end

  it "embeds YouTube and Vimeo videos, and tweets, from their links or their embed code" do
    fragment = Nokogiri::HTML5.fragment(render(<<~MD))
      ![talk](https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1m5s) ![](https://youtu.be/dQw4w9WgXcQ) ![](https://vimeo.com/76979871)

      ![](https://x.com/jack/status/20)

      <iframe width="560" src="https://www.youtube.com/embed/dQw4w9WgXcQ" onload="x()"></iframe>

      <blockquote class="twitter-tweet"><p>just setting up</p>&mdash; jack <a href="https://twitter.com/jack/status/20?ref_src=twsrc%5Etfw">March 21, 2006</a></blockquote> <script async src="https://platform.twitter.com/widgets.js"></script>
    MD
    frames = fragment.css("iframe")
    expect(frames.map { it["src"] }).to eq([
      "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ?start=65",
      "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ",
      "https://player.vimeo.com/video/76979871",
      "https://platform.twitter.com/embed/Tweet.html?id=20&dnt=true&theme=dark",
      "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ",
      "https://platform.twitter.com/embed/Tweet.html?id=20&dnt=true&theme=dark"
    ])
    expect(frames.first.to_h).to include("title" => "talk", "class" => "media media-video", "sandbox" => Markdown::Media::SANDBOX)
    expect(frames[3].to_h).to include("class" => "media media-tweet", "scrolling" => "no", "data-controller" => "tweet")
    expect(frames.first.to_h).not_to include("scrolling", "data-controller")
    expect(frames.flat_map { it.attributes.keys }).not_to include("onload", "width")
    expect(fragment.css("script, blockquote")).to be_empty
  end

  it "holds back media from hosts it doesn't trust, behind a button to load it" do
    fragment = Nokogiri::HTML5.fragment(render(<<~MD, id: "message_1"))
      ![a cat](https://evil.test/cat.png?q=secret) ![ok](https://example.com/ok.png)

      ![](https://evil.test/clip.mp4)

      <video src="https://example.com/a.mp4" poster="https://evil.test/p.png"></video>
    MD
    image, clip, video = fragment.css(".media-blocked")
    expect(image.to_h).to eq(
      "class" => "media-blocked", "id" => "message_1_media_0",
      "data-controller" => "blocked-media", "data-blocked-media-url-value" => "https://evil.test/cat.png?q=secret"
    )
    expect(image.at_css("button").to_h).to include("title" => "https://evil.test/cat.png?q=secret", "data-action" => "blocked-media#load")
    expect(image.at_css("button").text).to eq("Load image from evil.test")
    expect(image.at_css("template > a > img")["src"]).to eq("https://evil.test/cat.png?q=secret")
    expect(clip.at_css("button").text).to eq("Load video from evil.test")
    expect(video.at_css("button").text).to eq("Load video from evil.test")
    expect(video.at_css("template > video")["src"]).to eq("https://example.com/a.mp4")
    expect(loading_images(fragment).map { it["src"] }).to eq(["https://example.com/ok.png"])
    expect(loading_images(fragment).first["id"]).to eq("message_1_media_1")
  end

  it "trusts the trusted hosts by default" do
    TrustedMediaHost.create!(domain: "example.com")
    fragment = Nokogiri::HTML5.fragment(described_class.to_html("![a](https://cdn.example.com/a.png) ![b](https://elsewhere.test/b.png)"))
    expect(loading_images(fragment).map { it["src"] }).to eq(["https://cdn.example.com/a.png"])
    expect(fragment.css(".media-blocked button").map(&:text)).to eq(["Load image from elsewhere.test"])
  end

  it "opens links in a new tab" do
    link = Nokogiri::HTML5.fragment(render("https://example.com")).at_css("a")
    expect(link.to_h).to include("href" => "https://example.com", "target" => "_blank", "rel" => "noopener noreferrer")
  end

  it "highlights code blocks with Rouge, in the language they name, or plain" do
    fragment = Nokogiri::HTML5.fragment(render("```ruby\nputs \"<b>\"\n```\n\n```\nplain <i>\n```"))
    ruby, plain = fragment.css("pre.highlight")
    expect(ruby.at_css("span.nb").text).to eq("puts")
    expect(ruby.text).to eq(%(puts "<b>"\n))
    expect(plain.css("span")).to be_empty
    expect(plain.text).to eq("plain <i>\n")
  end

  it "is empty for nothing" do
    expect(render(nil)).to eq("")
  end
end
