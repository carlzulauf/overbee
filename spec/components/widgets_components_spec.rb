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

    it "keeps a column wide one to the left column beside one two wide" do
      narrow = widget(:about)
      expect(card(narrow)["class"]).not_to include("lg:col-start-1")
      wide = widget(:files, width: 2)
      project.widgets.reset
      expect(card(narrow)["class"]).to include("lg:col-start-1")
      expect(card(wide)["class"]).not_to include("lg:col-start-1")
    end

    it "can't move the first up or the last down" do
      first = widget(:about)
      last = widget(:notes)
      expect(card(first).at_css("button[form$=_up]")).to have_attribute("disabled")
      expect(card(first).at_css("button[form$=_down]")).not_to have_attribute("disabled")
      expect(card(last).at_css("button[form$=_down]")).to have_attribute("disabled")
    end

    it "loads a lazy kind's contents after the page, with a refresh button for them" do
      found = render_inline(described_class.new(widget: widget(:show_file), lazy: true))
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
    it "has every kind, those once per project as switches, the rest to add, and greys out those the project can't have" do
      allow_any_instance_of(Project).to receive(:github_repo).and_return(nil)
      Widgets.set_up(project)
      project.widgets.create!(kind: "notes")
      menu = render_inline(described_class.new(project: project.reload))
      picker = menu.at_css("#widget-picker[popover]")
      expect(picker["style"]).to be_nil # centered, with no anchor
      expect(picker.at_css("input[type=search][data-filter-target=input]")).to be_present

      groups = picker.css("section[data-filter-target=group]")
      expect(groups.map { it.at_css("h3").text.squish }).to eq(["Once per project · On or off", "As many as you like · Each adds another"])
      expect(groups[0].css("li[data-kind]").map { it["data-kind"] }).to eq(%w[about files ruby_processes pull_requests download_video])
      expect(groups[1].css("li[data-kind]").map { it["data-kind"] }).to eq(%w[notes show_file])
      expect(picker.css("[role=switch][aria-checked=true]").map { it.at_css(".font-medium").text }).to eq(["About", "Files", "Ruby processes"])
      expect(picker.at_css("li[data-kind=notes]").text).to include("1 on the page")
      expect(picker.at_css("li[data-kind=notes]")["data-filter-text"]).to eq("notes notes in markdown, with links and images")

      pulls = picker.at_css("li[data-kind=pull_requests] [aria-disabled=true]")
      expect(pulls["title"]).to eq("app isn't hosted on GitHub")
      expect(pulls["aria-description"]).to eq("app isn't hosted on GitHub")
      expect(picker.at_css("li[data-kind=pull_requests] button")).to be_nil

      # Switches that are on take it off; the rest add one
      expect(menu.at_css("form#widget-picker-about input[name=_method]")["value"]).to eq("delete")
      expect(menu.at_css("form#widget-picker-notes input[name=kind]")["value"]).to eq("notes")
      expect(menu.at_css("form#widget-picker-pull_requests")).to be_nil
    end
  end

  describe ProjectMenuComponent do
    it "kills the project's session, coming back to its page, and adds a widget" do
      project.session = Tmux::SessionInfo.new("app", 1, 0, Time.current, Time.current, "/src/app")
      menu = render_inline(described_class.new(project:))
      buttons = menu.css("#project-menu button")
      expect(buttons.map { it.text.squish }).to eq(["Kill", "Add a widget"])
      expect(buttons[0]["form"]).to eq("project-kill")
      expect(buttons[1]["popovertarget"]).to eq("widget-picker")
      kill = menu.at_css("form#project-kill")
      expect(kill["action"]).to eq("/hosts/local/sessions/app")
      expect(kill.at_css("input[name=return_to]")["value"]).to eq("/hosts/local/projects/app")
      expect(kill["data-turbo-confirm"]).to eq("Kill app on local?")
      expect(menu.at_css("#widget-picker")).to be_present
    end

    it "can't kill a project that isn't running" do
      kill = render_inline(described_class.new(project:)).at_css("#project-menu button")
      expect(kill).to have_attribute("disabled")
      expect(kill["title"]).to eq("app isn't running")
    end
  end

  # Each renders at each width, as the page's grid gives it 1 to 3 columns
  describe "each kind, at each width" do
    before do
      allow_any_instance_of(Widgets::PullRequests).to receive(:to_review).and_return(
        Widgets::PullRequests::Result.new(pull_requests: [Widgets::PullRequests::PullRequest.new(
          number: 7, title: "Fix it", url: "https://github.com/acme/app/pull/7", author: "zed", updated_at: 1.hour.ago, approvals: 1
        )], total: 1, fetched_at: Time.current)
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
      upload = project.uploads.sole
      wide = card(widget(:files))
      buttons = wide.css("[aria-label='File actions'] .btn")
      expect(buttons.map { it["title"] }).to eq(%w[View Share Download Delete])
      expect(buttons.map { it.text.strip }).to all(be_empty)
      expect(buttons.first["href"]).to eq("/hosts/local/projects/app/attachments/#{upload.id}")
      expect(buttons[1]["popovertarget"]).to eq("attachment-share-#{upload.id}")
      frame = wide.at_css("#attachment-share-#{upload.id} turbo-frame")
      expect(frame["src"]).to eq("/hosts/local/projects/app/attachments/#{upload.id}/share")
      expect(frame["loading"]).to eq("lazy")

      project.widgets.find_by!(kind: "files").update_settings("width" => "1")
      narrow = card(project.widgets.find_by!(kind: "files").widget)
      expect(narrow.at_css("[aria-label='File actions']")).to be_nil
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

    def result(**options) = Widgets::PullRequests::Result.new(**options)

    def answers(result) = allow_any_instance_of(Widgets::PullRequests).to receive(:to_review).and_return(result)

    it "links each to GitHub, with its author, when it was updated, its approvals, and when GitHub said so" do
      answers(result(pull_requests: prs, total: 4, fetched_at: 3.minutes.ago))
      found = card(widget(:pull_requests))
      expect(found.at_css("a[href='https://github.com/acme/app/pull/9283']").text.squish).to eq("#9283 Release deferred money")
      expect(found.text.squish).to include("zieski · 11 minutes ago", "0/2 approvals", "1 of the 4 that need review in acme/app · as of 3 minutes ago")
      expect(found.at_css("a[href^='https://github.com/acme/app/pulls?q=']").text).to eq("Open on GitHub")
      expect(found.at_css("a[href='https://github.com/acme/app']").text).to eq("acme/app")
    end

    it "stars the title of each whose review is requested of you" do
      requested = prs.first.with(number: 9300, title: "Pick me", url: "https://github.com/acme/app/pull/9300", requested: true)
      answers(result(pull_requests: [requested, *prs], total: 2, fetched_at: 1.minute.ago))
      [1, 2].each do |width|
        project.widgets.destroy_all
        found = card(widget(:pull_requests, width:))
        two_line = found.css("li > div:last-child a[href^='https://github.com/acme/app/pull/']").map { it.text.squish }
        expect(two_line).to eq(["#9300 ⭐Pick me", "#9283 Release deferred money"])
        # Wider, each has its row too, shown from @2xl up, in place of the two lines
        rows = found.css("li > div[class~='@2xl:flex'] a[href^='https://github.com/acme/app/pull/']").map { it.text.squish }
        expect(rows).to eq((width == 1) ? [] : ["⭐Pick me", "Release deferred money"])
        stars = found.css("li a[href^='https://github.com/acme/app/pull/']").group_by { it["href"] }
          .transform_values { |links| links.map { it.at_css("[role=img]")&.[]("aria-label") }.uniq }
        expect(stars).to eq("https://github.com/acme/app/pull/9300" => ["Your review is requested"], "https://github.com/acme/app/pull/9283" => [nil])
      end
    end

    it "refreshes in its frame when what it has is stale, as often as its settings say" do
      answers(result(pull_requests: prs, total: 1, fetched_at: 10.minutes.ago))
      allow_any_instance_of(Widgets::PullRequests).to receive(:stale?).and_return(true)
      record = project.widgets.create!(kind: "pull_requests")
      record.update_settings("refresh_seconds" => "60", "auto_refresh" => "0")
      found = card(record.widget)
      expect(found["data-controller"]).to eq("stale-refresh")
      expect(found["data-stale-refresh-url-value"]).to eq("/hosts/local/projects/app/widgets/#{record.id}?refresh=stale")
      expect(found["data-stale-refresh-force-url-value"]).to eq("/hosts/local/projects/app/widgets/#{record.id}?refresh=force")
      expect(found["data-stale-refresh-stale-value"]).to eq("true")
      expect(found["data-stale-refresh-auto-value"]).to eq("false")
      expect(found["data-stale-refresh-seconds-value"]).to eq("60")
      expect(found.at_css("turbo-frame[data-stale-refresh-target=frame]")["src"]).to be_nil
      expect(found.at_css("button[data-action='stale-refresh#refresh']")).to be_present
    end

    it "has the machines page's refresh controls in its settings" do
      found = card(widget(:pull_requests))
      refresh = found.at_css("[popover] form [data-controller=refresh-field]")
      expect(refresh.at_css("input[type=checkbox][name='settings[auto_refresh]']")).to have_attribute("checked")
      expect(refresh.at_css("input[type=hidden][name='settings[auto_refresh]']")["value"]).to eq("0")
      seconds = refresh.at_css("input[type=number][name='settings[refresh_seconds]']")
      expect([seconds["value"], seconds["min"], seconds["max"]]).to eq(%w[300 30 3600])
      expect(refresh.at_css("input[type=range]")["name"]).to be_nil
    end

    it "asks GitHub the first time, and says when none need review, or what went wrong" do
      answers(result)
      expect(card(widget(:pull_requests)).text).to include("Asking GitHub…")

      answers(result(fetched_at: Time.current))
      expect(card(project.widgets.last.widget).text).to include("None need review in acme/app")

      answers(result(error: "gh couldn't"))
      expect(card(project.widgets.last.widget).text).to include("gh couldn't")

      answers(result(pull_requests: prs, total: 1, fetched_at: 1.hour.ago, error: "gh couldn't"))
      expect(card(project.widgets.last.widget).text).to include("Release deferred money", "Couldn't refresh: gh couldn't")
    end

    it "has a Review button last in each row once a review skill's picked, starting a chat with it and the pull request" do
      answers(result(pull_requests: prs, total: 1, fetched_at: 1.minute.ago))
      expect(card(widget(:pull_requests, width: 2)).css("a.btn").map(&:text)).not_to include("Review")

      href = "/hosts/local/projects/app/chats/new?message=%2Fn2-good-review+https%3A%2F%2Fgithub.com%2Facme%2Fapp%2Fpull%2F9283"
      [1, 2].each do |width|
        project.widgets.destroy_all
        row = card(widget(:pull_requests, width:, review_skill: "n2-good-review")).at_css("li > div")
        review = row.element_children.last
        expect(review.text).to eq("Review")
        expect(review["href"]).to eq(href)
        expect(review["data-turbo-frame"]).to eq("_top")
      end
    end

    it "picks a review skill in its settings, review skills first" do
      project.chats.create!(environment: {"skills" => {"project" => %w[zeta-review alpha n2-good-review beta].map { |name|
        {"dir" => "/src/app/.agents/skills/#{name}", "frontmatter" => "name: #{name}\ndescription: #{name.titleize}"}
      }}})
      form = card(widget(:pull_requests)).at_css("[popover] form")
      options = form.css("select[name='settings[review_skill]'] option")
      expect(options.map(&:text)).to eq(%w[None n2-good-review zeta-review alpha beta])
      expect(options.first["value"]).to eq("")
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

    it "highlights a file whose extension is several languages', or that only its #! line names" do
      expect(Markdown.highlight_file("int main;", "a.h")).to include("<span")
      expect(Markdown.highlight_file("#!/usr/bin/env ruby\nputs 1", "console")).to include("<span")
      expect(Markdown.highlight_file(%({"a": 1}), "config.jsonc")).to include("<span")
      expect(Markdown.highlight_file("just words", "notes")).not_to include("<span")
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
