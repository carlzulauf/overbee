require "rails_helper"

RSpec.describe Markdown::Attached do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:attachments) { Attachments.new(project) }
  let(:base) { "/hosts/local/projects/app/uploads" }
  let(:pages) { "/hosts/local/projects/app/attachments" }

  def attach(filename, content_type, to: project, body: "data")
    to.uploads.attach(io: StringIO.new(body), filename:, content_type:, identify: false)
    to.uploads.includes(:blob).order(:id).last
  end

  def render(text, attachments: self.attachments, id: "message_1")
    Nokogiri::HTML5.fragment(Markdown.to_html(text, id:, trust: Markdown::Trust.none, attachments:))
  end

  it "shows an image, linked to its page, whatever the trusted hosts" do
    chart = attach("chart.png", "image/png")
    html = render("![the chart](attachment:#{chart.id})")
    img = html.at_css("a > img")
    expect(img["src"]).to eq("#{base}/#{chart.id}")
    expect(img.parent.to_h).to eq("href" => "#{pages}/#{chart.id}", "target" => "_blank", "rel" => "noopener noreferrer")
    expect(img["alt"]).to eq("the chart")
    expect(img["id"]).to eq("message_1_media_0")
    expect(html.css(".media-blocked, template")).to be_empty
  end

  it "uses the filename when there's no alt text" do
    chart = attach("chart.png", "image/png")
    expect(render("![](attachment:#{chart.id})").at_css("img")["alt"]).to eq("chart.png")
  end

  it "plays video and audio" do
    clip = attach("clip.mp4", "video/mp4")
    song = attach("song.mp3", "audio/mpeg")
    html = render("![a clip](attachment:#{clip.id})\n\n<audio src=\"attachment:#{song.id}\"></audio>")
    expect(html.at_css("video")).to have_attributes(to_h: include("src" => "#{base}/#{clip.id}", "controls" => "", "id" => "message_1_media_0", "title" => "a clip"))
    expect(html.at_css("audio")["src"]).to eq("#{base}/#{song.id}")
    expect(html.at_css("audio")["id"]).to eq("message_1_media_1")
  end

  it "links to the page of a PDF, text, or anything else it doesn't show" do
    pdf = attach("report.pdf", "application/pdf")
    yaml = attach("tproj.yml", "text/x-yaml")
    zip = attach("logs.zip", "application/zip", body: "PK\0\0")
    html = render("![](attachment:#{pdf.id}) ![](attachment:#{yaml.id}) ![](attachment:#{zip.id})")
    links = html.css(".attachment-file a")
    expect(links.map { it["href"] }).to eq([pdf, yaml, zip].map { "#{pages}/#{it.id}" })
    expect(links.map { it["target"] }.uniq).to eq(["_blank"])
    expect(links.map(&:text)).to eq(%w[report.pdf tproj.yml logs.zip])
    expect(links.last.parent.at_css("small").text).to eq("(ZIP, 4 Bytes)")
    expect(html.css("img")).to be_empty
  end

  it "shows an SVG as an image, which runs no script there" do
    svg = attach("logo.svg", "image/svg+xml")
    img = render("![](attachment:#{svg.id})").at_css("a > img")
    expect(img["src"]).to eq("#{base}/#{svg.id}")
    expect(Attachments.markdown(svg)).to eq("![logo.svg](attachment:#{svg.id})")
  end

  it "never shows HTML in the page, but links to open it" do
    page = attach("page.html", "text/html")
    html = render("<img src=\"attachment:#{page.id}\">")
    expect(html.css("img, iframe")).to be_empty
    expect(html.at_css(".attachment-file a")["href"]).to eq("#{pages}/#{page.id}")
    expect(Attachments.markdown(page)).to eq("[page.html](attachment:#{page.id})")
  end

  it "links to a file's page from a link, whatever its type" do
    types = {"access.log" => "text/plain", "chart.png" => "image/png", "page.html" => "text/html", "logs.zip" => "application/zip"}
    types.each do |filename, type|
      file = attach(filename, type)
      link = render("[the file](attachment:#{file.id})").at_css("a")
      expect(link.to_h).to eq("href" => "#{pages}/#{file.id}", "target" => "_blank", "rel" => "noopener noreferrer")
      expect(link.text).to eq("the file")
    end
  end

  it "doesn't find another project's files, or ones that are gone" do
    other = hosts(:local).projects.create!(key: "other", directory: "/src/other")
    theirs = attach("secret.png", "image/png", to: other)
    html = render("![x](attachment:#{theirs.id}) [log](attachment:999999)")
    expect(html.text.strip).to eq("attachment #{theirs.id} (not found) log (attachment 999999 not found)")
    expect(html.css("img, a")).to be_empty
  end

  it "leaves references as text without a project" do
    html = render("![chart](attachment:4) [log](attachment:5)", attachments: nil)
    expect(html.text.strip).to eq("chart attachment:4 log (attachment:5)")
    expect(html.css("img, a")).to be_empty
  end

  it "looks each file up once a render" do
    chart = attach("chart.png", "image/png")
    queries = []
    callback = ->(*, payload) { queries << payload[:sql] if payload[:sql].include?("active_storage_attachments") }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      render(Array.new(5) { "![](attachment:#{chart.id})" }.join("\n\n"))
    end
    expect(queries.size).to eq(1)
  end

  it "keeps media ids in their places, among other media" do
    chart = attach("chart.png", "image/png")
    html = render("![a](https://example.com/a.png) ![](attachment:#{chart.id}) ![b](https://example.com/b.png)")
    expect(html.at_css("img[src='#{base}/#{chart.id}']")["id"]).to eq("message_1_media_1")
    expect(html.css(".media-blocked").map { it["id"] }).to eq(%w[message_1_media_0 message_1_media_2])
  end

  it "won't take a path for an attachment" do
    html = render("![x](/hosts/local/projects/app/uploads/1) [y](attachment:../1)")
    expect(html.css("img")).to be_empty
    expect(html.at_css("a")&.[]("href")).to be_blank
  end
end
