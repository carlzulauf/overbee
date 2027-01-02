require "rails_helper"

RSpec.describe SharedAttachments do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:request) { instance_double(ActionDispatch::Request, base_url: "https://overbee.test") }

  def attach(filename, content_type, slug: nil, public: true)
    project.uploads.attach(io: StringIO.new("data"), filename:, content_type:, identify: false)
    upload = project.uploads.includes(:blob).order(:id).last
    AttachmentShare.create!(attachment: upload, slug:, public:) if slug
    upload
  end

  def render(text)
    Nokogiri::HTML5.fragment(Markdown.to_html(text, trust: Markdown::Trust.none, attachments: described_class.new(project, request)))
  end

  it "shows and links to what's shared at its public URL" do
    chart = attach("chart.png", "image/png", slug: "chart")
    zip = attach("logs.zip", "application/zip", slug: "logs")
    html = render("![a chart](attachment:#{chart.id}) [the logs](attachment:#{zip.id}) ![](attachment:#{zip.id})")
    expect(html.at_css("img")["src"]).to eq("https://overbee.test/s/chart/file")
    expect(html.css("a").map { it["href"] }).to eq(%w[https://overbee.test/s/chart/file https://overbee.test/s/logs https://overbee.test/s/logs])
    expect(html.to_html).not_to include("/hosts/")
  end

  it "has [PRIVATE] in place of the rest, names and all, whether they're there or not" do
    secret = attach("secret.png", "image/png")
    stopped = attach("stopped.png", "image/png", slug: "stopped", public: false)
    html = render("![my secret](attachment:#{secret.id}) [it was shared](attachment:#{stopped.id}) [gone](attachment:999999)")
    expect(html.text.strip).to eq("[PRIVATE] [PRIVATE] [PRIVATE]")
    expect(html.css("img, a")).to be_empty
  end
end
