require "rails_helper"
require_relative "../support/sign_in_helpers"

RSpec.describe "a project's page", type: :request do
  let(:sessions) { [Tmux::SessionInfo.new("ob", 2, 0, Time.current, Time.current, "/src/overbee")] }
  let(:tproj) { [TprojProject.new("key" => "overbee", "abbr" => "ob", "session" => "ob", "dir" => "/src/overbee", "exists" => true)] }

  before do
    allow_any_instance_of(Tmux).to receive(:sessions) { sessions }
    allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
    allow_any_instance_of(Project).to receive(:git) { Project::Git.new(branch: "main", changes: 2, commit: "abc123 A commit") }
  end

  def file(name, type, body = "hello")
    Rack::Test::UploadedFile.new(StringIO.new(body), type, original_filename: name)
  end

  def project = hosts(:local).projects.find_by!(key: "overbee")

  it "needs a sign in" do
    get "/hosts/local/projects/overbee"
    expect(response).to redirect_to(sign_in_url)
  end

  context "signed in" do
    before { sign_in }

    it "shows the project, its host and branch, with Project first and active in the tools" do
      get "/hosts/local/projects/overbee"

      page = Nokogiri::HTML(response.body)
      expect(page.text).to include("/src/overbee", "main", "2 changes", "abc123 A commit", "Drop files here")
      tools = page.css("nav.join a")
      expect(tools.map { it["title"] }.first(2)).to eq(%w[Project rbbot])
      expect(tools.first["aria-current"]).to eq("page")
      expect(tools[1]["href"]).to eq("/hosts/local/projects/overbee/chats/new")
    end

    it "has Overbee's name going home and the project's logo reloading the page" do
      get "/hosts/local/projects/overbee"

      navbar = Nokogiri::HTML(response.body).at_css(".navbar")
      expect(navbar.at_css("a.btn").text).to eq("Overbee")
      expect(navbar.at_css("a.btn")["href"]).to eq("/")
      expect(navbar.at_css("a[aria-label=overbee]")["href"]).to eq("/hosts/local/projects/overbee")
    end

    it "uploads files, lists ten at a time, newest first, and loads the next ten" do
      post "/hosts/local/projects/overbee/uploads", params: {files: (1..12).map { file("f#{it}.txt", "text/plain") }}
      expect(response).to redirect_to("/hosts/local/projects/overbee")
      expect(project.uploads.count).to eq(12)

      get "/hosts/local/projects/overbee"
      page = Nokogiri::HTML(response.body)
      expect(page.css("#uploads a.link").size).to eq(10)
      more = page.at_css("turbo-frame#uploads_10 a")
      expect(more.text).to eq("Load 10 more")

      get more["href"]
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("turbo-frame#uploads_10").css("a.link").size).to eq(2)
      expect(page.at_css("turbo-frame#uploads_20")).to be_nil
    end

    it "answers the chat composer's fetch with the line for each file" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("a.txt", "text/plain"), file("b.csv", "text/csv", "x,y")]},
        headers: {"Accept" => "application/json"}, xhr: true
      a, b = project.uploads.order(:id)
      expect(JSON.parse(response.body)).to eq("attachments" => [
        {"id" => a.id, "line" => "[Attached: a.txt (text/plain, 5 Bytes), attachment:#{a.id}]"},
        {"id" => b.id, "line" => "[Attached: b.csv (text/csv, 3 Bytes), attachment:#{b.id}]"}
      ])
    end

    it "answers the drop area's fetch with no content" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("a.txt", "text/plain")]}, xhr: true
      expect(response).to have_http_status(:no_content)
    end

    it "updates the Files widget's list as files are dropped and deleted, without a reload" do
      get "/hosts/local/projects/overbee"
      project = hosts(:local).projects.find_by!(key: "overbee")
      stream = "#{project.to_gid_param}:uploads"
      expect(Nokogiri::HTML(response.body).at_css("section[data-widget=files] turbo-cable-stream-source")).to be_present

      expect { post "/hosts/local/projects/overbee/uploads", params: {files: [file("a.txt", "text/plain")]}, xhr: true }
        .to have_broadcasted_to(stream).with(a_string_including("a.txt"))
      expect { delete "/hosts/local/projects/overbee/uploads/#{project.uploads.sole.id}" }
        .to have_broadcasted_to(stream).with(a_string_including("Nothing's been uploaded yet."))
    end

    it "shows safe files in place, downloads the rest, and deletes them" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("a.txt", "text/plain"), file("x.html", "text/html", "<script>1</script>"),
        file("a.zip", "application/zip")]}
      text, html, zip = project.uploads.sort_by(&:id)

      get "/hosts/local/projects/overbee/uploads/#{text.id}"
      expect(response.body).to eq("hello")
      expect(response.headers["Content-Disposition"]).to start_with("inline")
      expect(response.headers["Content-Security-Policy"]).to include("sandbox")

      get "/hosts/local/projects/overbee/uploads/#{html.id}"
      expect(response.headers["Content-Disposition"]).to start_with("inline")
      expect(response.headers["Content-Security-Policy"]).to be_nil

      get "/hosts/local/projects/overbee/uploads/#{zip.id}"
      expect(response.headers["Content-Disposition"]).to start_with("attachment")

      get "/hosts/local/projects/overbee/uploads/#{text.id}/download"
      expect(response.headers["Content-Disposition"]).to start_with("attachment")

      delete "/hosts/local/projects/overbee/uploads/#{text.id}"
      expect(response).to redirect_to("/hosts/local/projects/overbee")
      expect(project.uploads.count).to eq(2)
    end

    it "serves an SVG in place, its script sandboxed in an origin of its own" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("logo.svg", "image/svg+xml", "<svg xmlns='http://www.w3.org/2000/svg'/>")]}
      get "/hosts/local/projects/overbee/uploads/#{project.uploads.last.id}"
      expect(response.headers["Content-Disposition"]).to start_with("inline")
      policy = response.headers["Content-Security-Policy"]
      expect(policy).to include("sandbox allow-scripts", "default-src 'none'")
      expect(policy).not_to include("allow-same-origin")
    end

    it "says which chat a model's upload came from, linked to the message" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("mine.txt", "text/plain")]}
      chat = project.chats.create!(title: "Draw a chart")
      message = chat.messages.create!(role: "assistant")
      call = message.tool_calls.create!(call_id: "c1", name: "upload_attachment", arguments: {"path" => "chart.png"}, status: "done")
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("png"), filename: "chart.png", content_type: "image/png",
        metadata: {"source" => "rbbot", "chat_id" => chat.id, "tool_call_id" => call.id})
      project.uploads.attach(blob)

      get "/hosts/local/projects/overbee"
      rows = Nokogiri::HTML(response.body).css("#uploads p.text-xs")
      expect(rows.first.text.squish).to end_with("ago · from Draw a chart")
      expect(rows.first.at_css("a")["href"]).to eq("/hosts/local/projects/overbee/chats/#{chat.id}?at=message_#{message.id}#message_#{message.id}")
      expect(rows.last.text).not_to include("from")
    end

    it "views a file on its own page, under the project's header, its name leading back and no tool active" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("clip.mp4", "video/mp4", "mp4")]}
      clip = project.uploads.sole

      get "/hosts/local/projects/overbee"
      view = Nokogiri::HTML(response.body).at_css("#uploads a.btn[title=View]")
      expect(view["href"]).to eq("/hosts/local/projects/overbee/attachments/#{clip.id}")
      expect(view["target"]).to be_nil

      get view["href"]
      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("h1 a")["href"]).to eq("/hosts/local/projects/overbee")
      # the desktop app's Project tab
      expect(JSON.parse(page.at_css("script#overbee-page").text)).to include("key" => "overbee", "tool" => "home")
      expect(page.css("nav[aria-label=Tools] a")).not_to be_empty
      expect(page.css("nav[aria-label=Tools] a[aria-current]")).to be_empty
      expect(page.at_css("##{ProjectMenuComponent::ID}")).to be_nil
      video = page.at_css("main video[controls]")
      expect(video["src"]).to eq("/hosts/local/projects/overbee/uploads/#{clip.id}")
      expect(page.text).to include("clip.mp4", "attachment:#{clip.id}")
    end

    it "frames a page, with nothing held back, and a PDF on its own page, and says why a binary file isn't shown" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("x.html", "text/html", "<p>hi</p>"),
        file("doc.pdf", "application/pdf", "%PDF"), file("a.zip", "application/zip", "PK\0\0")]}
      html, pdf, zip = project.uploads.sort_by(&:id)
      frame = ->(upload) {
        get "/hosts/local/projects/overbee/attachments/#{upload.id}"
        Nokogiri::HTML(response.body).at_css("main iframe")
      }

      expect(frame.call(html)["src"]).to eq("/hosts/local/projects/overbee/uploads/#{html.id}")
      expect(frame.call(html)["sandbox"]).to be_nil
      expect(frame.call(pdf)["src"]).to eq("/hosts/local/projects/overbee/uploads/#{pdf.id}")
      expect(frame.call(zip)).to be_nil
      expect(response.body).to include("This is a binary file (application/zip)", "Download it to open it.")
    end

    it "shows text on its own page as the Show file widget does, but JSON as it's written" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("a.yml", "text/x-yaml", "abbr: dotb"),
        file("a.json", "application/json", %({"a":1})), file("a.md", "text/markdown", "# Title\n\n[it](attachment:0)")]}
      yaml, json, markdown = project.uploads.sort_by(&:id).map do |upload|
        get "/hosts/local/projects/overbee/attachments/#{upload.id}"
        Nokogiri::HTML(response.body).at_css("main [data-view]")
      end

      expect(yaml.at_css("pre.highlight .na").text).to eq("abbr")
      expect(json.at_css("pre.highlight").text).to eq(%({"a":1}))
      expect(json.css("pre.highlight span")).not_to be_empty
      expect(markdown.at_css(".markdown h1").text).to eq("Title")
      expect(markdown.text).to include("attachment 0 not found")
    end

    it "views a file raw, by itself in the browser, between Share and Download" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("a.yml", "text/x-yaml", "a: 1"),
        file("x.html", "text/html", "<p>hi</p>"), file("logo.svg", "image/svg+xml", "<svg xmlns='http://www.w3.org/2000/svg'/>")]}
      yaml, html, svg = project.uploads.sort_by(&:id).map do |upload|
        get "/hosts/local/projects/overbee/attachments/#{upload.id}"
        button = Nokogiri::HTML(response.body).at_css("[aria-label='File actions'] .btn[title='View Raw']")
        expect(button["href"]).to eq("/hosts/local/projects/overbee/attachments/#{upload.id}?raw=true")
        get button["href"]
        expect(response.headers["Content-Disposition"]).to start_with("inline")
        [response.body, response.headers["Content-Type"], response.headers["Content-Security-Policy"]]
      end

      expect(yaml).to match(["a: 1", "text/plain; charset=utf-8", a_string_including("sandbox")])
      expect(html).to match(["<p>hi</p>", a_string_starting_with("text/html"), nil])
      expect(svg).to match([a_string_including("<svg"), a_string_starting_with("image/svg+xml"), a_string_including("sandbox")])
    end

    it "plays a video from the list in a dialog, and shows anything else's extension" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("clip.mp4", "video/mp4", "mp4"), file("notes.txt", "text/plain")]}
      clip = project.uploads.find { it.filename.to_s == "clip.mp4" }

      get "/hosts/local/projects/overbee"
      page = Nokogiri::HTML(response.body)
      play = page.at_css("#uploads button[data-action='video-dialog#open']")
      expect(play["aria-label"]).to eq("Play clip.mp4")
      dialog = page.at_css("dialog#upload_#{clip.id}_player")
      expect(dialog.at_css("video")["src"]).to eq("/hosts/local/projects/overbee/uploads/#{clip.id}")
      expect(dialog.at_css("button[aria-label=Close]")).to be_present
      expect(dialog.at_css("form.modal-backdrop")).to be_present
      expect(page.css("#uploads dialog").size).to eq(1)
      expect(page.css("#uploads span.uppercase").map(&:text)).to eq(["txt"])
    end

    it "shows another project's upload on neither project's page" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("a.txt", "text/plain")]}
      hosts(:local).projects.create!(key: "other", directory: "/src/other")
      get "/hosts/local/projects/other/attachments/#{project.uploads.first.id}"
      expect(response).to have_http_status(:not_found)
    end

    it "won't serve another project's upload" do
      post "/hosts/local/projects/overbee/uploads", params: {files: [file("a.txt", "text/plain")]}
      other = hosts(:local).projects.create!(key: "other", directory: "/src/other")
      get "/hosts/local/projects/other/uploads/#{project.uploads.first.id}"
      expect(response).to have_http_status(:not_found)
      expect(other.uploads).to be_empty
    end
  end
end
