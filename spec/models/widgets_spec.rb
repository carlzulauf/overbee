require "rails_helper"

RSpec.describe Widgets do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }

  before { allow_any_instance_of(Project).to receive(:github_repo).and_return("acme/app") }

  it "has each kind by its key, each with a title, a description and a component" do
    expect(described_class.kinds.keys).to eq(%w[about files ruby_processes pull_requests notes show_file download_video])
    described_class.kinds.each_value do |kind|
      expect(kind.title).to be_present
      expect(kind.description).to be_present
      expect("#{kind.name}Component".constantize).to be < Widgets::BaseComponent
    end
  end

  it "gives a project the default ones the first time, in order, and never again" do
    described_class.set_up(project)
    expect(project.widgets.ordered.map(&:kind)).to eq(%w[about files ruby_processes])
    expect(project.widgets.ordered.map { it.settings["width"] }).to eq([1, 2, 1])

    project.widgets.find_by!(kind: "files").destroy
    described_class.set_up(project.reload)
    expect(project.widgets.map(&:kind)).to eq(%w[about ruby_processes])
  end
end

RSpec.describe ProjectWidget do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }

  before { allow_any_instance_of(Project).to receive(:github_repo).and_return("acme/app") }

  it "goes last, with its kind's defaults" do
    project.widgets.create!(kind: "about")
    notes = project.widgets.create!(kind: "notes")
    expect(notes.position).to eq(1)
    expect(notes.settings).to eq("width" => 1, "title" => nil, "body" => nil)
  end

  it "casts and validates its settings, keeping only its kind's" do
    record = project.widgets.create!(kind: "pull_requests")
    expect(record.update_settings("approvals" => "3", "width" => "2", "evil" => "x")).to be(true)
    expect(record.reload.settings).to eq("width" => 2, "approvals" => 3, "limit" => 10, "auto_refresh" => true, "refresh_seconds" => 300, "review_skill" => nil)
    expect(record.widget.approvals).to eq(3)

    expect(record.update_settings("width" => "4", "approvals" => "0")).to be(false)
    expect(record.errors[:settings]).to contain_exactly("Width is 1, 2 or 3 columns", "Approvals must be greater than 0")
    expect(record.reload.settings["width"]).to eq(2)
  end

  it "has one of a single kind, but many of the rest" do
    project.widgets.create!(kind: "about")
    expect(project.widgets.create(kind: "about").errors[:kind]).to eq(["Already on this page"])
    2.times { project.widgets.create!(kind: "notes") }
    expect(project.widgets.where(kind: "notes").count).to eq(2)
  end

  it "can't be a kind the project can't have, or one there isn't" do
    allow_any_instance_of(Project).to receive(:github_repo).and_return(nil)
    expect(project.widgets.create(kind: "pull_requests").errors[:kind]).to eq(["app isn't hosted on GitHub"])
    expect(project.widgets.create(kind: "weather").errors[:kind]).to eq(["is not included in the list"])
  end

  it "moves up and down among the project's others, but not past the ends" do
    about, files, notes = %w[about files notes].map { project.widgets.create!(kind: it) }
    notes.move!(-1)
    expect(project.widgets.ordered.map(&:kind)).to eq(%w[about notes files])
    about.move!(-1)
    files.move!(1)
    expect(project.widgets.ordered.map(&:kind)).to eq(%w[about notes files])
    about.move!(1)
    expect(project.widgets.ordered.map(&:kind)).to eq(%w[notes about files])
  end

  it "goes with its project" do
    project.widgets.create!(kind: "about")
    expect { project.destroy }.to change(described_class, :count).by(-1)
  end
end

RSpec.describe Project, "on GitHub" do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }

  def remotes(*lines) = lines.map { "#{it} (fetch)\n#{it} (push)\n" }.join

  it "finds owner/name in a GitHub remote, by SSH or HTTPS" do
    expect(described_class.github_repo_in(remotes("origin\tgit@github.com:n2publishing/portal.git"))).to eq("n2publishing/portal")
    expect(described_class.github_repo_in(remotes("origin\thttps://github.com/rails/rails"))).to eq("rails/rails")
    expect(described_class.github_repo_in(remotes("origin\tssh://git@github.com/acme/my.app.git"))).to eq("acme/my.app")
    expect(described_class.github_repo_in(remotes("origin\tgit@mrks.io:underbee"))).to be_nil
    expect(described_class.github_repo_in(remotes("origin\tgit@github.com.evil.io:acme/app"))).to be_nil
  end

  it "takes the remote gh would, from several" do
    found = described_class.github_repo_in(remotes("mrks\tgit@mrks.io:overbee", "fork\tgit@github.com:me/app", "origin\tgit@github.com:carl/overbee.git"))
    expect(found).to eq("carl/overbee")
    expect(described_class.github_repo_in(remotes("origin\tgit@github.com:me/app", "upstream\tgit@github.com:acme/app"))).to eq("acme/app")
  end

  it "asks its host, and says none when the host can't say" do
    allow(project.host).to receive(:run).with("git", "-C", "/src/app", "remote", "-v")
      .and_return(Host::Result.new(remotes("origin\tgit@github.com:acme/app.git"), true))
    expect(project.github_repo).to eq("acme/app")

    other = hosts(:local).projects.create!(key: "other", directory: "/src/other")
    allow(other.host).to receive(:run).and_return(Host::Result.new("", false))
    expect(other.github_repo).to be_nil
  end
end

RSpec.describe Widgets::PullRequests do
  let(:project) { hosts(:local).projects.create!(key: "portal", directory: "/src/portal") }

  # As gh pr list --json gives them, from n2publishing/portal
  def pr(number, updated, *reviews, draft: false)
    {"number" => number, "title" => "PR #{number}", "url" => "https://github.com/n2publishing/portal/pull/#{number}",
     "author" => {"login" => "author#{number}"}, "isDraft" => draft, "updatedAt" => updated,
     "latestReviews" => reviews.map { |login, state| {"author" => {"login" => login}, "state" => state} }}
  end

  let(:list) do
    [
      pr(9234, "2026-12-03T17:12:46Z", ["a", "COMMENTED"], ["b", "APPROVED"], ["c", "APPROVED"], ["d", "APPROVED"]),
      pr(9283, "2026-12-03T22:57:39Z", ["a", "COMMENTED"]),
      pr(9280, "2026-12-03T22:06:07Z", ["b", "APPROVED"]),
      pr(9290, "2026-12-03T23:30:00Z", draft: true),
      pr(9259, "2026-12-02T20:03:40Z", ["b", "APPROVED"], ["c", "CHANGES_REQUESTED"]),
      pr(9211, "2026-12-03T23:00:00Z", ["b", "APPROVED"], ["c", "APPROVED"])
    ]
  end

  def skills(*names)
    {"skills" => {"project" => names.map { {"dir" => "/src/portal/.agents/skills/#{it}", "frontmatter" => "description: #{it}"} }}}
  end

  it "offers skills matching review first, then the rest, each by name, keeping the one picked" do
    expect(described_class.sort_skills(%w[deploy Code-Review alpha n2-good-review])).to eq(%w[Code-Review n2-good-review alpha deploy])

    project.chats.create!(environment: skills("deploy", "n2-good-review"))
    project.chats.create!(environment: skills("full-send", "n2-good-review"))
    hosts(:local).projects.create!(key: "other", directory: "/src/other").chats.create!(environment: skills("elsewhere"))
    expect(described_class.skill_names(project)).to eq(%w[n2-good-review deploy full-send])

    ContextToggle.set(:skill, "deploy", false)
    widget = described_class.new(project:, settings: {"review_skill" => "gone-review"})
    expect(widget.review_skill_choices).to eq([["None", ""], *%w[gone-review n2-good-review full-send].map { [it, it] }])
  end

  it "starts a review with the skill picked and the pull request's URL" do
    pull = described_class::PullRequest.new(number: 5, title: "Hi", url: "https://github.com/n2publishing/portal/pull/5", author: "a", updated_at: Time.current, approvals: 0)
    expect(described_class.new(project:).review_message(pull)).to be_nil
    expect(described_class.new(project:, settings: {review_skill: "n2-good-review"}).review_message(pull))
      .to eq("/n2-good-review https://github.com/n2publishing/portal/pull/5")
  end

  it "needs review if it's not a draft and has fewer approvals than needed, last updated first" do
    needing = described_class.needing_review(list, 2)
    expect(needing.map(&:number)).to eq([9283, 9280, 9259])
    expect(needing.map(&:approvals)).to eq([0, 1, 1])
    expect(needing.first).to have_attributes(author: "author9283", title: "PR 9283", url: "https://github.com/n2publishing/portal/pull/9283")
    expect(described_class.needing_review(list, 3).map(&:number)).to eq([9211, 9283, 9280, 9259])
  end

  describe "what gh said, kept" do
    let(:cache) { ActiveSupport::Cache::MemoryStore.new }

    before do
      allow(Rails).to receive(:cache).and_return(cache)
      allow_any_instance_of(Project).to receive(:github_repo).and_return("n2publishing/portal")
    end

    def widget(**settings) = described_class.new(project:, settings: settings.stringify_keys)

    def gh_answers(output, success: true, requested: "[]")
      allow(project.host).to receive(:run)
        .with("gh", "pr", "list", "--repo", "n2publishing/portal", "--state", "open", "--limit", "100",
          "--search", "draft:false sort:updated-desc", "--json", described_class::FIELDS, timeout: 20)
        .and_return(Host::Result.new(output, success))
      allow(project.host).to receive(:run)
        .with("gh", "pr", "list", "--repo", "n2publishing/portal", "--state", "open", "--limit", "100",
          "--search", "review-requested:@me sort:updated-desc", "--json", described_class::FIELDS, timeout: 20)
        .and_return(Host::Result.new(requested, success))
    end

    it "puts those requested of you first, starred, even approved ones or drafts" do
      gh_answers(list.to_json, requested: [list[0], pr(9300, "2026-12-01T00:00:00Z", draft: true)].to_json)
      widget.refresh!
      result = widget.to_review
      expect(result.pull_requests.map(&:number)).to eq([9234, 9300, 9283, 9280, 9259])
      expect(result.pull_requests.map(&:requested)).to eq([true, true, false, false, false])
      expect(result.pull_requests.first.approvals).to eq(3)
      expect(result.total).to eq(5)
    end

    it "is stale if it's from before review requests were asked for" do
      cache.write(["widgets/pull_requests", "local", "n2publishing/portal"], {list: list, at: Time.current})
      expect(widget).to be_stale
      expect(widget.to_review.pull_requests.map(&:number)).to eq([9283, 9280, 9259])
    end

    it "is asked of gh on the project's host, kept, and shows as many as its limit" do
      gh_answers(list.to_json)
      expect(widget.to_review).not_to be_loaded
      expect(widget).to be_stale

      widget.refresh!
      result = widget(limit: 2).to_review
      expect(result.pull_requests.map(&:number)).to eq([9283, 9280])
      expect(result.total).to eq(3)
      expect(result.fetched_at).to be_within(1.second).of(Time.current)
      expect(project.host).to have_received(:run).twice # all open ones, and those requested of you
    end

    it "is asked again only once it's older than its refresh, unless it's forced" do
      gh_answers(list.to_json)
      widget.refresh!
      widget.refresh!
      expect(project.host).to have_received(:run).twice
      widget.refresh!(force: true)
      expect(project.host).to have_received(:run).exactly(4).times

      travel 301.seconds do
        expect(widget).to be_stale
        expect(widget(refresh_seconds: 600)).not_to be_stale
        widget.refresh!
        expect(project.host).to have_received(:run).exactly(6).times
      end
    end

    it "keeps what it had, saying why it couldn't refresh, when gh can't say" do
      gh_answers("", success: false)
      failed = widget.tap(&:refresh!)
      expect(failed.to_review.error).to include("gh couldn't list n2publishing/portal's pull requests on local", "gh auth status")
      expect(failed.to_review).not_to be_loaded

      gh_answers(list.to_json)
      widget.refresh!
      gh_answers("<html>")
      stale = widget.tap { it.refresh!(force: true) }.to_review
      expect(stale.error).to eq("gh's answer for n2publishing/portal wasn't the JSON expected")
      expect(stale.pull_requests.map(&:number)).to eq([9283, 9280, 9259])
    end

    it "has its refresh within 30 seconds and an hour" do
      expect(widget(refresh_seconds: 10)).not_to be_valid
      expect(widget(refresh_seconds: 3600)).to be_valid
    end
  end

  it "isn't for a project that's not on GitHub" do
    allow(project).to receive(:github_repo).and_return(nil)
    expect(described_class.unavailable_reason(project)).to eq("portal isn't hosted on GitHub")
  end
end

RSpec.describe ProjectFile do
  let(:dir) { Pathname(Dir.mktmpdir("overbee-project")) }
  let(:outside) { Pathname(Dir.mktmpdir("overbee-outside")) }
  let(:project) { hosts(:local).projects.create!(key: "app", directory: dir.to_s) }

  after { FileUtils.rm_rf([dir, outside]) }

  def file(path) = described_class.new(project, path)

  it "is shown as its name says" do
    expect(%w[README.md notes.markdown data.json page.html logo.PNG clip.webm app.rb notes.txt archive.zip].map { file(it).view })
      .to eq(%i[markdown markdown json html image video text text text])
  end

  it "reads a file in the project's directory, as text, up to a limit" do
    dir.join("lib").mkpath
    dir.join("lib/app.rb").write("puts :hi\n")
    expect(file("lib/app.rb").text).to eq("puts :hi\n")
    expect(file("lib/app.rb").size).to eq(9)

    dir.join("big.txt").write("é" * described_class::TEXT_LIMIT)
    big = file("big.txt")
    expect(big).to be_truncated
    expect(big.text.bytesize).to be <= described_class::TEXT_LIMIT
    expect(big.text).to be_valid_encoding
  end

  it "is nil as text when it's binary, and reads whole for the browser" do
    dir.join("logo.png").binwrite("\x89PNG\r\n\x1A\n\0\0\0")
    expect(file("logo.png").text).to be_nil
    expect(file("logo.png").raw).to eq("\x89PNG\r\n\x1A\n\0\0\0".b)
  end

  it "won't go outside the project's directory, by .. or a symlink, or to what isn't there or isn't a file" do
    outside.join("secret.txt").write("secret")
    File.symlink(outside.join("secret.txt"), dir.join("link.txt"))
    dir.join("sub").mkpath
    expect { file("../#{outside.basename}/secret.txt").text }.to raise_error(described_class::Error, /outside the project's directory/)
    expect { file("link.txt").text }.to raise_error(described_class::Error, /outside the project's directory/)
    expect { file("/etc/passwd").text }.to raise_error(described_class::Error, /isn't relative/)
    expect { file("missing.txt").text }.to raise_error(described_class::Error, /There's no missing.txt/)
    expect { file("sub").text }.to raise_error(described_class::Error, "sub isn't a file")
    expect { file("").text }.to raise_error(described_class::Error, /Choose a file/)
  end
end
