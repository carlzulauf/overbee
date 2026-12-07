require "rails_helper"
require_relative "../support/sign_in_helpers"

RSpec.describe "a project's Download video widget", type: :request do
  include ActiveJob::TestHelper

  let(:tproj) { [TprojProject.new("key" => "overbee", "abbr" => "ob", "session" => "ob", "dir" => "/src/overbee", "exists" => true)] }
  let(:base) { "/hosts/local/projects/overbee" }
  let(:url) { "https://x.com/someone/status/123" }

  before do
    allow_any_instance_of(Tmux).to receive(:sessions).and_return([])
    allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
    allow_any_instance_of(Project).to receive(:git) { Project::Git.new(branch: "main", changes: 0, commit: nil) }
    allow_any_instance_of(Project).to receive(:github_repo).and_return(nil)
    allow(VideoDownloader).to receive(:available?).and_return(true)
  end

  def project = hosts(:local).projects.find_by!(key: "overbee")

  def page = Nokogiri::HTML(response.body)

  it "needs a sign in" do
    post "#{base}/video_downloads", params: {url:}
    expect(response).to redirect_to(sign_in_url)
  end

  context "signed in, with the widget" do
    before do
      sign_in
      get base
      post "#{base}/widgets", params: {kind: "download_video"}
    end

    def widget = project.widgets.find_by!(kind: "download_video")

    it "has a box to paste a link into, listening for its downloads" do
      get base
      card = page.at_css("section[data-widget=download_video]")
      expect(card.at_css("h2").text).to eq("Download video")
      expect(card.at_css("form[action='#{base}/video_downloads'] input[type=url][name=url][required]")).to be_present
      expect(card.at_css("turbo-cable-stream-source")).to be_present
      expect(card.text).to include("Nothing's been downloaded yet.")
    end

    it "downloads a link pasted into it, and lists it as it goes" do
      post "#{base}/video_downloads", params: {url:}
      expect(response).to redirect_to("#{base}#project_widget_#{widget.id}")
      download = project.video_downloads.sole
      expect(download.url).to eq(url)
      expect(VideoDownloadJob).to have_been_enqueued.with(download.id)

      get base
      row = page.at_css("##{ActionView::RecordIdentifier.dom_id(download)}")
      expect(row["data-status"]).to eq("queued")
      expect(row.at_css("progress")).to be_present
    end

    it "says what's wrong with one that isn't a link" do
      post "#{base}/video_downloads", params: {url: "javascript:alert(1)"}
      follow_redirect!
      expect(response.body).to include("Couldn&#39;t download it: Url isn&#39;t a web address")
      expect(project.video_downloads).to be_empty
    end

    it "lists one done with its files, and one failed with why, to ask rbbot about" do
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("video"), filename: "Clip [123].mp4")
      project.uploads.attach(blob)
      upload = project.uploads.sole
      done = project.video_downloads.create!(url:, status: "done", upload_ids: [upload.id])
      failed = project.video_downloads.create!(url: "https://www.facebook.com/watch?v=1", status: "failed", error: "Cannot parse data")

      get base
      expect(page.at_css("##{ActionView::RecordIdentifier.dom_id(done)} a[href='#{base}/uploads/#{upload.id}']").text).to eq("Clip [123].mp4")
      failed_row = page.at_css("##{ActionView::RecordIdentifier.dom_id(failed)}")
      expect(failed_row.text).to include("Cannot parse data")
      expect(failed_row.at_css("form[action='#{base}/video_downloads/#{failed.id}/ask_rbbot'] button").text.strip).to eq("Ask rbbot")
    end

    it "asks rbbot about a failed one in a new chat, and goes to it" do
      server = ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) }
      server.llm_models.create!(model_id: "qwen3:30b", enabled: true)
      failed = project.video_downloads.create!(url:, status: "failed", error: "HTTP Error 403")
      post "#{base}/video_downloads/#{failed.id}/ask_rbbot"
      chat = failed.reload.chat
      expect(response).to redirect_to("#{base}/chats/#{chat.to_param}")
      expect(chat.messages.first.content).to include(url, "HTTP Error 403")

      post "#{base}/video_downloads/#{failed.id}/ask_rbbot"
      expect(project.chats.count).to eq(1)
    end

    it "takes one off the list, keeping its files" do
      download = project.video_downloads.create!(url:, status: "done")
      delete "#{base}/video_downloads/#{download.id}"
      expect(response).to redirect_to("#{base}#project_widget_#{widget.id}")
      expect(project.video_downloads).to be_empty
    end
  end

  it "can't be added without yt-dlp" do
    allow(VideoDownloader).to receive(:available?).and_return(false)
    sign_in
    get base
    post "#{base}/widgets", params: {kind: "download_video"}
    follow_redirect!
    expect(response.body).to include("yt-dlp isn&#39;t installed on overbee&#39;s machine")
  end
end
