require "rails_helper"

RSpec.describe "widgets' components", type: :component do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }

  before do
    allow_any_instance_of(Project).to receive(:github_repo).and_return("acme/app")
    allow_any_instance_of(Project).to receive(:git) { Project::Git.new(branch: "main", changes: 0, commit: "abc123 A commit") }
  end

  def widget(kind, **settings)
    record = project.widgets.create!(kind:)
    record.update_settings(settings.stringify_keys) if settings.any?
    record.widget
  end

  def card(widget) = render_inline(widget.component).at_css("section.card")

  describe WidgetCardComponent do
    it "spans its width, with its title, its menu and its settings" do
      found = card(widget(:notes, title: "Ideas", width: 3))
      expect(found["class"]).to include("lg:col-span-3")
      expect(found.at_css("h2").text).to eq("Ideas")
      expect(found.css("ul[popover] li button").map { it.text.strip }).to eq(["Settings…", "Move up", "Move down", "Remove"])
      form = found.at_css("[popover] form[action='/hosts/local/projects/app/widgets/#{project.widgets.last.id}']")
      expect(form.css("label").map(&:text)).to eq(%w[Title Notes Width])
      expect(form.at_css("select option[selected]")["value"]).to eq("3")
      expect(form.at_css("textarea")["name"]).to eq("settings[body]")
    end

    it "can't move the first up or the last down" do
      first = widget(:about)
      last = widget(:notes)
      expect(card(first).at_css("button[form$=_up]")).to have_attribute("disabled")
      expect(card(first).at_css("button[form$=_down]")).not_to have_attribute("disabled")
      expect(card(last).at_css("button[form$=_down]")).to have_attribute("disabled")
    end

    it "loads a lazy kind's contents after the page, with a refresh button for them" do
      found = render_inline(described_class.new(widget: widget(:pull_requests), lazy: true))
      frame = found.at_css("turbo-frame")
      expect(frame["src"]).to eq("/hosts/local/projects/app/widgets/#{project.widgets.last.id}")
      expect(frame["loading"]).to eq("lazy")
      expect(found.at_css("a[title=Refresh]")["data-turbo-frame"]).to eq(frame["id"])
    end

    it "says why, in place of its contents, when the project can't have it now" do
      record = widget(:pull_requests)
      allow_any_instance_of(Project).to receive(:github_repo).and_return(nil)
      found = render_inline(described_class.new(widget: record, lazy: true))
      expect(found.text).to include("app isn't hosted on GitHub")
      expect(found.at_css("turbo-frame")).to be_nil
    end
  end

  describe WidgetPickerComponent do
    it "lists every kind, checking the single ones on the page, and greying out those the project can't have" do
      allow_any_instance_of(Project).to receive(:github_repo).and_return(nil)
      Widgets.set_up(project)
      menu = render_inline(described_class.new(project: project.reload))
      expect(menu.css("li[data-kind]").map { it["data-kind"] }).to eq(Widgets.kinds.keys)
      expect(menu.css("[role=menuitemcheckbox][aria-checked=true]").map { it.text.squish.split.first }).to eq(%w[About Files Ruby])

      pulls = menu.at_css("li[data-kind=pull_requests]")
      expect(pulls["class"]).to include("menu-disabled")
      expect(pulls.at_css("[aria-disabled=true]")["title"]).to eq("app isn't hosted on GitHub")
      expect(pulls.at_css("[aria-disabled=true]")["aria-description"]).to eq("app isn't hosted on GitHub")
      expect(pulls.at_css("button")).to be_nil
      expect(menu.at_css("form#widget-picker-pull_requests")).to be_nil

      # Checked ones come off, the rest are added
      expect(menu.at_css("form#widget-picker-about input[name=_method]")["value"]).to eq("delete")
      expect(menu.at_css("form#widget-picker-notes input[name=kind]")["value"]).to eq("notes")
    end
  end

  # Each renders at each width, as the page's grid gives it 1 to 3 columns
  describe "each kind, at each width" do
    before do
      allow_any_instance_of(Widgets::PullRequests).to receive(:to_review).and_return(
        Widgets::PullRequests::Result.new(pull_requests: [Widgets::PullRequests::PullRequest.new(
          number: 7, title: "Fix it", url: "https://github.com/acme/app/pull/7", author: "zed", updated_at: 1.hour.ago, approvals: 1
        )], total: 1)
      )
      allow_any_instance_of(ProjectFile).to receive_messages(size: 12, text: "puts :hi\n", truncated?: false)
    end

    Widgets.kinds.each_key do |kind|
      Widgets::Base::WIDTHS.each do |width|
        it "renders #{kind} #{width} wide" do
          settings = (kind == "show_file") ? {path: "app.rb", width:} : {width:}
          found = card(widget(kind, **settings))
          expect(found["class"]).to include("lg:col-span-#{width}")
          expect(found.at_css("h2").text).to be_present
        end
      end
    end
  end

  describe Widgets::FilesComponent do
    it "is simpler a column wide, with its files' names, sizes and ages, and a way to delete each" do
      project.uploads.attach(io: StringIO.new("hi"), filename: "notes.txt", content_type: "text/plain")
      wide = card(widget(:files))
      expect(wide.css("a.btn").map(&:text)).to include("View", "Download")

      project.widgets.find_by!(kind: "files").update_settings("width" => "1")
      narrow = card(project.widgets.find_by!(kind: "files").widget)
      expect(narrow.css("a.btn").map(&:text)).not_to include("View", "Download")
      expect(narrow.at_css("button[aria-label='Delete notes.txt']")).to be_present
      expect(narrow.text).to include("notes.txt", "2 Bytes")
    end

    it "loads more files as simply as it lists them" do
      more = render_inline(UploadsPageComponent.new(project:, uploads: [], more: true, offset: 0, compact: true)).at_css("a")
      expect(more["href"]).to eq("/hosts/local/projects/app/uploads?compact=1&offset=10")
      more = render_inline(UploadsPageComponent.new(project:, uploads: [], more: true, offset: 0)).at_css("a")
      expect(more["href"]).to eq("/hosts/local/projects/app/uploads?offset=10")
    end
  end

  describe Widgets::PullRequestsComponent do
    let(:prs) do
      [Widgets::PullRequests::PullRequest.new(number: 9283, title: "Release deferred money", url: "https://github.com/acme/app/pull/9283",
        author: "zieski", updated_at: 11.minutes.ago, approvals: 0)]
    end

    it "links each to GitHub, with its author, when it was updated and its approvals" do
      allow_any_instance_of(Widgets::PullRequests).to receive(:to_review).and_return(Widgets::PullRequests::Result.new(pull_requests: prs, total: 4))
      found = card(widget(:pull_requests))
      expect(found.at_css("a[href='https://github.com/acme/app/pull/9283']").text.squish).to eq("#9283 Release deferred money")
      expect(found.text.squish).to include("zieski · 11 minutes ago", "0/2 approvals", "1 of the 4 that need review in acme/app")
      expect(found.at_css("a[href^='https://github.com/acme/app/pulls?q=']").text).to eq("Open on GitHub")
    end

    it "says when none need review, or what went wrong" do
      allow_any_instance_of(Widgets::PullRequests).to receive(:to_review).and_return(Widgets::PullRequests::Result.new)
      expect(card(widget(:pull_requests)).text).to include("None need review in acme/app")

      allow_any_instance_of(Widgets::PullRequests).to receive(:to_review).and_return(Widgets::PullRequests::Result.new(error: "gh couldn't"))
      expect(card(project.widgets.last.widget).text).to include("gh couldn't")
    end
  end

  describe Widgets::NotesComponent do
    it "renders its Markdown, sanitized, with the project's files" do
      upload = project.uploads.attach(io: StringIO.new("png"), filename: "logo.png", content_type: "image/png").attachments.last
      found = card(widget(:notes, body: "## Plan\n\n[docs](https://example.com) ![logo](attachment:#{upload.id})\n\n<script>alert(1)</script>"))
      expect(found.at_css(".markdown h2").text).to eq("Plan")
      expect(found.at_css(".markdown a[href='https://example.com']")["target"]).to eq("_blank")
      expect(found.at_css(".markdown img")["src"]).to eq("/hosts/local/projects/app/uploads/#{upload.id}")
      expect(found.at_css("script")).to be_nil
    end

    it "asks for notes while it has none" do
      expect(card(widget(:notes)).text).to include("Nothing here yet.", "Write some notes")
    end
  end

  describe Widgets::ShowFileComponent do
    def shown(path, text: "", size: text.bytesize)
      allow_any_instance_of(ProjectFile).to receive_messages(size:, text:, truncated?: size > ProjectFile::TEXT_LIMIT)
      card(widget(:show_file, path:))
    end

    def file_path = "/hosts/local/projects/app/widgets/#{project.widgets.last.id}/file"

    it "highlights source code, and shows plain text as it is" do
      expect(shown("app.rb", text: "def hi = :hi\n").at_css("pre.highlight span.k").text).to eq("def")
      expect(shown("notes.txt", text: "just <b>text</b>").at_css("pre.highlight").text).to eq("just <b>text</b>")
    end

    it "renders Markdown, and makes JSON pretty" do
      expect(shown("README.md", text: "# Hi").at_css(".markdown h1").text).to eq("Hi")
      expect(shown("data.json", text: '{"a":[1,2]}').at_css("pre.highlight").text).to eq(%({\n  "a": [\n    1,\n    2\n  ]\n}))
      expect(shown("bad.json", text: "{nope").at_css("pre.highlight").text).to eq("{nope")
    end

    it "shows a page in a sandboxed frame, and an image or a video, from its file address" do
      frame = shown("index.html").at_css("iframe")
      expect(frame["src"]).to eq(file_path)
      expect(frame["sandbox"]).to eq("allow-scripts")
      expect(shown("logo.png").at_css("img")["src"]).to eq(file_path)
      expect(shown("clip.mp4").at_css("video[controls]")["src"]).to eq(file_path)
    end

    it "says when it's binary, too big, only partly shown, or can't be found" do
      allow_any_instance_of(ProjectFile).to receive_messages(size: 3, text: nil)
      expect(card(widget(:show_file, path: "app.zip")).text.squish).to include("app.zip is a binary file (3 Bytes). Open it")
      expect(shown("huge.mp4", size: 60.megabytes).text).to include("huge.mp4 is over 50 MB")
      expect(shown("log.txt", text: "x", size: 1.megabyte).text).to include("The first 512 KB of 1 MB.")

      allow_any_instance_of(ProjectFile).to receive(:size).and_raise(ProjectFile::Error, "There's no gone.txt in /src/app")
      expect(card(widget(:show_file, path: "gone.txt")).text).to include("There's no gone.txt in /src/app")
    end
  end
end
