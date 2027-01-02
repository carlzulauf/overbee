require "rails_helper"
require_relative "../support/sign_in_helpers"

RSpec.describe "sharing a project's upload publicly", type: :request do
  let(:sessions) { [Tmux::SessionInfo.new("ob", 2, 0, Time.current, Time.current, "/src/overbee")] }
  let(:tproj) { [TprojProject.new("key" => "overbee", "abbr" => "ob", "session" => "ob", "dir" => "/src/overbee", "exists" => true)] }
  let(:share_path) { "/hosts/local/projects/overbee/attachments/#{upload.id}/share" }
  let(:upload) { project.uploads.sole }

  before do
    allow_any_instance_of(Tmux).to receive(:sessions) { sessions }
    allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
    allow_any_instance_of(Project).to receive(:git) { Project::Git.new(branch: "main", changes: 0, commit: "abc123 A commit") }
    sign_in
    post "/hosts/local/projects/overbee/uploads", params: {files: [file("chart.png", "image/png", "png")]}
  end

  def file(name, type, body)
    Rack::Test::UploadedFile.new(StringIO.new(body), type, original_filename: name)
  end

  def project = hosts(:local).projects.find_by!(key: "overbee")

  def share(**attributes)
    patch share_path, params: {share: attributes}, as: :turbo_stream
  end

  # Without the session's cookie, as someone the link's given to is
  def sign_out = cookies.delete(ApplicationController::SESSION_COOKIE.to_s)

  it "has Share, Download and Delete as icon buttons, and Share's form disabled with a random slug until it's shared" do
    get "/hosts/local/projects/overbee/attachments/#{upload.id}"

    page = Nokogiri::HTML(response.body)
    buttons = page.css("[aria-label='File actions'] .btn")
    expect(buttons.map { it["title"] }).to eq(["Share", "View Raw", "Download", "Delete"])
    expect(buttons.map { it["aria-label"] }).to eq(["Share", "View Raw", "Download", "Delete"])
    expect(buttons.map { it.text.strip }).to all(be_empty)
    expect(buttons.first["popovertarget"]).to eq("attachment-share-#{upload.id}")

    form = page.at_css("#attachment-share-#{upload.id} form#attachment_share_#{upload.id}")
    expect(form.at_css("input[type=checkbox][name='share[public]']")["checked"]).to be_nil
    expect(form.at_css("fieldset")["disabled"]).to be_present
    expect(form.at_css("label.input span").text).to eq("http://www.example.com/s/")
    expect(form.at_css("#share_slug")["value"]).to match(/\A[A-Za-z0-9]{4}\z/)
    expect(form.at_css("[data-attachment-share-target=save]")["class"]).to include("hidden")
    expect(AttachmentShare.count).to eq(0)
  end

  it "loads Share's form into the Files widget's popover, in the frame it's sent back into" do
    get share_path, headers: {"Turbo-Frame" => "attachment_share_frame_#{upload.id}"}

    expect(response).to have_http_status(:ok)
    frame = Nokogiri::HTML(response.body).at_css("turbo-frame#attachment_share_frame_#{upload.id}")
    form = frame.at_css("form#attachment_share_#{upload.id}")
    expect(form["action"]).to eq(share_path)
    expect(form.at_css("#share_slug")["value"]).to match(/\A[A-Za-z0-9]{4}\z/)
    expect(AttachmentShare.count).to eq(0)
  end

  it "shares it with its slug, which anyone can then see, signed out, without the nav bar, header or Delete" do
    share(public: "1", slug: "Ab12")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(%(<turbo-stream action="replace" target="attachment_share_#{upload.id}">), "http://www.example.com/s/Ab12")
    expect(AttachmentShare.sole).to have_attributes(attachment: upload, slug: "Ab12", public: true)

    sign_out
    get "/s/Ab12"
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css(".navbar")).to be_nil
    expect(page.css("nav[aria-label=Tools]")).to be_empty
    expect(page.css("[aria-label='File actions'] .btn").map { it["title"] }).to eq(["Share", "View Raw", "Download"])
    expect(page.text).not_to include("attachment:#{upload.id}")
    expect(page.at_css("main img")["src"]).to eq("/s/Ab12/file")
    link = page.at_css("#attachment-share-#{upload.id} input[readonly]")
    expect(link["value"]).to eq("http://www.example.com/s/Ab12")
    expect(page.at_css("#attachment-share-#{upload.id} button[data-action='clipboard#copy']").text.strip).to eq("Copy")
    expect(page.at_css("#attachment-share-#{upload.id} form")).to be_nil

    get "/s/Ab12/file"
    expect(response.body).to eq("png")
    expect(response.headers["Content-Disposition"]).to start_with("inline")
    expect(response.headers["Content-Security-Policy"]).to include("sandbox")
    get "/s/Ab12?raw=true"
    expect(response.body).to eq("png")
    expect(response.headers["Content-Disposition"]).to start_with("inline")
    get "/s/Ab12/download"
    expect(response.headers["Content-Disposition"]).to start_with("attachment")
  end

  it "starts its link with the public URL set in Settings, whatever address the page is seen at" do
    Setting.public_url = "https://overbee.example.com"
    share(public: "1", slug: "Ab12")
    expect(response.body).to include("https://overbee.example.com/s/Ab12")

    sign_out
    get "/s/Ab12"
    expect(Nokogiri::HTML(response.body).at_css("#attachment-share-#{upload.id} input[readonly]")["value"]).to eq("https://overbee.example.com/s/Ab12")
  end

  it "changes its slug, the old link going nowhere, and won't take one that's taken or malformed" do
    share(public: "1", slug: "Ab12")
    share(slug: "my-chart")
    expect(AttachmentShare.sole.slug).to eq("my-chart")
    get "/s/Ab12"
    expect(response).to have_http_status(:not_found)
    get "/s/my-chart"
    expect(response).to have_http_status(:ok)

    post "/hosts/local/projects/overbee/uploads", params: {files: [file("other.png", "image/png", "png")]}
    other = project.uploads.order(:id).last
    patch "/hosts/local/projects/overbee/attachments/#{other.id}/share", params: {share: {public: "1", slug: "my-chart"}}, as: :turbo_stream
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("The slug has already been taken")

    share(slug: "no spaces")
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("can only have letters, digits, - and _")
    expect(AttachmentShare.find_by!(attachment: upload).slug).to eq("my-chart")
  end

  it "stops sharing it, keeping its slug for sharing again, and goes with the upload" do
    share(public: "1", slug: "Ab12")
    share(public: "0")
    expect(AttachmentShare.sole).to have_attributes(slug: "Ab12", public: false)
    get "/s/Ab12"
    expect(response).to have_http_status(:not_found)
    get "/s/Ab12/file"
    expect(response).to have_http_status(:not_found)

    get "/hosts/local/projects/overbee/attachments/#{upload.id}"
    expect(Nokogiri::HTML(response.body).at_css("#share_slug")["value"]).to eq("Ab12")

    delete "/hosts/local/projects/overbee/uploads/#{upload.id}"
    expect(AttachmentShare.count).to eq(0)
  end

  it "needs a sign in to share, and a project's own upload" do
    hosts(:local).projects.create!(key: "other", directory: "/src/other")
    patch "/hosts/local/projects/other/attachments/#{upload.id}/share", params: {share: {public: "1", slug: "nope"}}, as: :turbo_stream
    expect(response).to have_http_status(:not_found)

    sign_out
    share(public: "1", slug: "nope")
    expect(response).to redirect_to(sign_in_url)
    expect(AttachmentShare.count).to eq(0)
  end
end
