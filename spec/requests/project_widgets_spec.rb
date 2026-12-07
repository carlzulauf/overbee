require "rails_helper"
require_relative "../support/sign_in_helpers"

RSpec.describe "a project's widgets", type: :request do
  let(:tproj) { [TprojProject.new("key" => "overbee", "abbr" => "ob", "session" => "ob", "dir" => "/src/overbee", "exists" => true)] }
  let(:github_repo) { "carl/overbee" }

  before do
    allow_any_instance_of(Tmux).to receive(:sessions).and_return([])
    allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
    allow_any_instance_of(Project).to receive(:git) { Project::Git.new(branch: "main", changes: 0, commit: nil) }
    allow_any_instance_of(Project).to receive(:github_repo) { github_repo }
  end

  def project = hosts(:local).projects.find_by!(key: "overbee")

  def page = Nokogiri::HTML(response.body)

  def widgets_url = "/hosts/local/projects/overbee/widgets"

  it "needs a sign in" do
    post widgets_url, params: {kind: "notes"}
    expect(response).to redirect_to(sign_in_url)
  end

  context "signed in" do
    before do
      sign_in
      get "/hosts/local/projects/overbee"
    end

    it "shows the default ones the first time, with the project menu after the tools" do
      expect(page.css("[data-controller=masonry] > section").map { it["data-widget"] }).to eq(%w[about files ruby_processes])
      expect(page.at_css("header nav[aria-label=Tools] + button[popovertarget=project-menu]")).to be_present
      expect(page.at_css("#project-menu button[popovertarget=widget-picker]")).to be_present
      expect(page.css("#widget-picker li[data-kind]").size).to eq(Widgets.kinds.size)
    end

    it "keeps the ones taken off off, and says how to add some when there are none" do
      project.widgets.each { delete "#{widgets_url}/#{it.id}" }
      expect(response).to redirect_to("/hosts/local/projects/overbee")
      get "/hosts/local/projects/overbee"
      expect(page.css("section[data-widget]")).to be_empty
      expect(page.text).to include("No widgets. Add some from the")
    end

    it "adds one from Add a widget, to the end, which refreshes in its frame what it shows when it's stale" do
      post widgets_url, params: {kind: "pull_requests"}
      record = project.widgets.ordered.last
      expect(response).to redirect_to("/hosts/local/projects/overbee#project_widget_#{record.id}")
      expect(record.kind).to eq("pull_requests")

      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      pr = {"number" => 7, "title" => "Fix it", "url" => "u", "author" => {"login" => "zed"},
            "isDraft" => false, "updatedAt" => 1.hour.ago.iso8601, "latestReviews" => []}
      allow_any_instance_of(Host).to receive(:run).with("gh", any_args).and_return(Host::Result.new([pr].to_json, true))
      allow_any_instance_of(Host).to receive(:run).with("gh", *Array.new(9) { anything }, "review-requested:@me sort:updated-desc", any_args)
        .and_return(Host::Result.new("[]", true))

      get "/hosts/local/projects/overbee"
      card = page.at_css("section[data-widget=pull_requests]")
      expect(card["data-stale-refresh-stale-value"]).to eq("true")
      expect(card.text).to include("Asking GitHub…")

      get "#{widgets_url}/#{record.id}?refresh=stale"
      expect(page.at_css("turbo-frame#frame_project_widget_#{record.id}").text).to include("#7 Fix it")

      get "/hosts/local/projects/overbee"
      card = page.at_css("section[data-widget=pull_requests]")
      expect(card["data-stale-refresh-stale-value"]).to eq("false")
      expect(card.text).to include("#7 Fix it", "as of less than a minute ago")
    end

    it "won't add a second of a single kind" do
      post widgets_url, params: {kind: "about"}
      expect(flash[:alert]).to eq("Couldn't add it: Kind Already on this page")
      expect(project.widgets.where(kind: "about").count).to eq(1)
    end

    context "for a project that's not on GitHub" do
      let(:github_repo) { nil }

      it "greys out PRs to review, and won't add it" do
        get "/hosts/local/projects/overbee"
        item = page.at_css("#widget-picker li[data-kind=pull_requests] [aria-disabled=true]")
        expect(item["title"]).to eq("overbee isn't hosted on GitHub")

        post widgets_url, params: {kind: "pull_requests"}
        expect(flash[:alert]).to eq("Couldn't add it: Kind overbee isn't hosted on GitHub")
        expect(project.widgets.where(kind: "pull_requests")).to be_empty
      end
    end

    it "saves its settings from its form, or says what's wrong with them" do
      post widgets_url, params: {kind: "notes"}
      record = project.widgets.ordered.last
      patch "#{widgets_url}/#{record.id}", params: {settings: {title: "Ideas", body: "**bold**", width: "2", kind: "about"}}
      expect(record.reload.settings).to eq("width" => 2, "title" => "Ideas", "body" => "**bold**")
      expect(record.kind).to eq("notes")

      get "/hosts/local/projects/overbee"
      notes = page.at_css("section[data-widget=notes]")
      expect(notes["class"]).to include("lg:col-span-2")
      expect(notes.at_css("h2").text).to eq("Ideas")
      expect(notes.at_css(".markdown strong").text).to eq("bold")

      patch "#{widgets_url}/#{record.id}", params: {settings: {width: "9"}}
      expect(flash[:alert]).to eq("Couldn't save its settings: Width is 1, 2 or 3 columns")
      expect(record.reload.settings["width"]).to eq(2)
    end

    it "kills the project's session from its menu, coming back to its page" do
      expect_any_instance_of(Tmux).to receive(:kill).with("ob")
      delete "/hosts/local/sessions/ob", params: {return_to: "/hosts/local/projects/overbee"}
      expect(response).to redirect_to("/hosts/local/projects/overbee")
    end

    it "goes home from a kill that would go somewhere else" do
      allow_any_instance_of(Tmux).to receive(:kill)
      delete "/hosts/local/sessions/ob", params: {return_to: "https://example.com/"}
      expect(response).to redirect_to("http://www.example.com/")
    end

    it "moves one up or down" do
      ruby = project.widgets.find_by!(kind: "ruby_processes")
      patch "#{widgets_url}/#{ruby.id}/move", params: {direction: "up"}
      expect(project.widgets.ordered.map(&:kind)).to eq(%w[about ruby_processes files])
      patch "#{widgets_url}/#{ruby.id}/move", params: {direction: "down"}
      expect(project.widgets.ordered.map(&:kind)).to eq(%w[about files ruby_processes])
    end

    it "is only another project's to change through its own" do
      other = hosts(:local).projects.create!(key: "other", directory: "/src/other")
      theirs = other.widgets.create!(kind: "notes")
      delete "#{widgets_url}/#{theirs.id}"
      expect(response).to have_http_status(:not_found)
      expect(ProjectWidget.exists?(theirs.id)).to be(true)
    end

    describe "a Show file widget's file" do
      let(:dir) { Pathname(Dir.mktmpdir("overbee-project")) }
      let(:tproj) { [TprojProject.new("key" => "overbee", "abbr" => "ob", "session" => "ob", "dir" => dir.to_s, "exists" => true)] }

      after { FileUtils.rm_rf(dir) }

      def show(path)
        post widgets_url, params: {kind: "show_file"}
        record = project.widgets.ordered.last
        patch "#{widgets_url}/#{record.id}", params: {settings: {path:}}
        record
      end

      it "is served sandboxed, as UploadsController serves uploads" do
        dir.join("page.html").write("<script>alert(1)</script>")
        get "#{widgets_url}/#{show("page.html").id}/file"
        expect(response.body).to eq("<script>alert(1)</script>")
        expect(response.media_type).to eq("text/html")
        expect(response.headers["Content-Security-Policy"]).to end_with("sandbox allow-scripts")
        expect(response.headers["X-Content-Type-Options"]).to eq("nosniff")
      end

      it "is shown in its frame, as what it is" do
        dir.join("README.md").write("# Hello")
        record = show("README.md")
        get "#{widgets_url}/#{record.id}"
        expect(page.at_css("turbo-frame#frame_project_widget_#{record.id} .markdown h1").text).to eq("Hello")
      end

      # A file beside the project's directory, wherever the temporary
      # directory is (a nix shell's is deeper than /tmp, so ../../etc/passwd
      # isn't there)
      it "isn't found outside the project's directory" do
        outside = Pathname(Dir.mktmpdir("overbee-outside"))
        outside.join("secret.txt").write("secret")
        get "#{widgets_url}/#{show("../#{outside.basename}/secret.txt").id}/file"
        expect(response).to have_http_status(:not_found)
        expect(response.body).to include("outside the project's directory")
        expect(response.body).not_to eq("secret")
      ensure
        FileUtils.rm_rf(outside) if outside
      end

      it "isn't there for other kinds" do
        get "#{widgets_url}/#{project.widgets.first.id}/file"
        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
