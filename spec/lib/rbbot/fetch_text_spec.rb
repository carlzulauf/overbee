require "rails_helper"

# lib/rbbot/ext/fetch_text.rb, loaded into a module of its own, so its
# methods don't land on every object here
RSpec.describe "the fetch_text extension" do
  let(:extension) { Module.new.tap { load Rails.root.join("lib/rbbot/ext/fetch_text.rb").to_s, it } }
  let(:fetch_text) { extension::FetchText }

  def markdown(html, base = "https://example.com/docs/") = fetch_text.markdown(html, base:)

  it "keeps a page's main text, as Markdown, without its scripts, styles and menus" do
    html = <<~HTML
      <html><head><title>Guide &amp; notes</title><style>p { color: red }</style><script>alert(1)</script></head>
      <body><nav><a href="/">Home</a></nav>
      <main>
        <h1>Install</h1>
        <p>Run   it with <code>gem install x</code>, then read <a href="api.html">the API</a>&nbsp;&mdash; or <a href="#top">don't</a>.</p>
        <ol><li><p>First</p></li><li>Second<ul><li>Nested</li></ul></li></ol>
        <pre><code>def x\n  1\nend</code></pre>
        <table><tr><th>Name</th><th>Size</th></tr><tr><td>a</td><td>1 &lt; 2</td></tr></table>
        <nav>On this page</nav>
      </main>
      <footer>© me</footer></body></html>
    HTML
    expect(markdown(html)).to eq(<<~MD.chomp)
      # Guide & notes

      URL: https://example.com/docs/

      # Install

      Run it with `gem install x`, then read [the API](https://example.com/docs/api.html) — or don't.

      1. First
      2. Second
        - Nested

      ```
      def x
        1
      end
      ```

      | Name | Size |
      | --- | --- |
      | a | 1 < 2 |
    MD
  end

  it "drops what's around the text when there's no main" do
    html = "<body><header>Logo</header><div><h2>Hello</h2><p>World<br>again</p></div><aside>ads</aside><footer>f</footer></body>"
    expect(markdown(html, nil)).to eq("## Hello\n\nWorld\nagain")
  end

  it "fetches a page, following redirects, and cuts long text" do
    stub_request(:get, "https://example.com/old").to_return(status: 301, headers: {"Location" => "/new"})
    stub_request(:get, "https://example.com/new")
      .to_return(body: "<title>New</title><main><p>#{"word " * 50}</p></main>", headers: {"Content-Type" => "text/html; charset=utf-8"})
    text = fetch_text.fetch("https://example.com/old", max: 50)
    expect(text).to start_with("# New\n\nURL: https://example.com/new\n\nword")
    expect(text).to end_with("[Cut at 50 of 286 characters: pass a larger max: for more.]")
  end

  it "returns text and JSON as they are, and says what it can't read" do
    stub_request(:get, "https://example.com/a.json").to_return(body: %({"a": "<b>"}), headers: {"Content-Type" => "application/json"})
    expect(fetch_text.fetch("https://example.com/a.json")).to eq(%({"a": "<b>"}))

    stub_request(:get, "https://example.com/a.pdf").to_return(body: "%PDF", headers: {"Content-Type" => "application/pdf"})
    expect { fetch_text.fetch("https://example.com/a.pdf") }.to raise_error(fetch_text::Error, /is a PDF: save it .* pdftotext/)

    stub_request(:get, "https://example.com/gone").to_return(status: [404, "Not Found"])
    expect { fetch_text.fetch("https://example.com/gone") }.to raise_error(fetch_text::Error, "https://example.com/gone answered 404 Not Found")
    expect { fetch_text.fetch("ftp://example.com") }.to raise_error(fetch_text::Error, "ftp://example.com isn't an http(s) URL")
  end

  it "reads a page in the charset it's in" do
    stub_request(:get, "https://example.com/latin")
      .to_return(body: "<p>caf\xE9</p>".b, headers: {"Content-Type" => "text/html; charset=iso-8859-1"})
    expect(fetch_text.fetch("https://example.com/latin")).to end_with("café")
  end
end
