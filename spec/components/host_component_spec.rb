require "rails_helper"

RSpec.describe HostComponent, type: :component do
  let(:host) { hosts(:local) }
  let(:session) { Tmux::SessionInfo.new("work", 2, 1, 5.minutes.ago, 1.day.ago, "/tmp") }
  let(:windows) { {"work" => [Tmux::WindowInfo.new("work", 1, true, "waiting", "claude")]} }

  def tproj(key, exists: true, distrobox: nil)
    TprojProject.new("key" => key, "session" => key, "dir" => "/src/#{key}", "exists" => exists, "distrobox" => distrobox)
  end

  def status(sessions:, windows: {}, tproj: [])
    projects = sessions && HostProjects.new(host, sessions:, tproj:, records: host.projects.to_a)
    MachinesController::HostStatus.new(host, projects, windows)
  end

  def render_status(project_action: ProjectAction::DEFAULT, **)
    render_inline(described_class.new(status: status(**), project_action:))
  end

  it "lists an active project inside its frame as its session, linking to the project's page" do
    page = render_status(sessions: [session], windows: windows)

    expect(page.at_css("turbo-frame#host_local")["src"]).to be_nil
    expect(page.at_css(".status")["class"]).to include("status-success")
    row = page.at_css("ul.list li.list-row")
    expect(row.at_css("a")["href"]).to eq("/hosts/local/projects/work")
    expect(row.text).to include("work", "2 windows · 1 attached", "? claude")
  end

  it "marks a project while one of its rbbot chats works, or waits on me" do
    app = host.projects.create!(key: "work", directory: "/tmp")
    notes = host.projects.create!(key: "notes", directory: "/notes", accessed_at: 1.day.ago)
    app.chats.create!(status: "generating")
    app.chats.create!(status: "waiting")
    notes.chats.create!(status: "generating")
    notes.chats.create!(status: "waiting", archived_at: Time.current)

    rows = render_status(sessions: [session]).css("li.list-row")
    marks = rows.to_h { |row| [row.at_css(".font-medium").children.first.text.strip, row.at_css(".font-medium .badge")&.text] }
    expect(marks).to eq("work" => "? rbbot", "notes" => "● rbbot")
  end

  it "says when an inactive project was last accessed, or that it hasn't been" do
    host.projects.create!(key: "notes", directory: "/notes", accessed_at: 3.days.ago)
    rows = render_status(sessions: [], tproj: [tproj("app")]).css("li.list-row")

    expect(rows.map { |row| row.at_css(".font-medium").text }).to eq(%w[notes app])
    expect(rows.map { |row| row.at_css(".text-xs").text }).to eq(["Accessed 3 days ago", "Not yet accessed"])
  end

  it "puts Project, rbbot, Terminal, Editor and Kill, each an icon named on hover, in the tools on an active project, none active" do
    allow(Editor).to receive(:available?).and_return(true)
    row = render_status(sessions: [session]).at_css("li.list-row")

    tools = row.css("nav.join > .btn")
    expect(tools.map { |tool| tool["title"] }).to eq(%w[Project rbbot Terminal Editor Kill])
    expect(tools.map { |tool| tool.at_css("svg[aria-hidden=true]") }).to all(be_present)
    expect(tools.first(4).map { |tool| tool["href"] }).to eq(%w[/hosts/local/projects/work /hosts/local/projects/work/chats/new /hosts/local/projects/work/terminal/new /hosts/local/projects/work/editor])
    expect(row.css("nav.join [aria-current], nav.join .btn-primary")).to be_empty

    form = row.at_css("form##{tools.last["form"]}")
    expect(form["action"]).to eq("/hosts/local/sessions/work")
    expect(form.at_css("input[name=_method]")["value"]).to eq("delete")
    expect(form["data-turbo-confirm"]).to eq("Kill work on local?")
  end

  it "kills the session a tproj project has, by its own name" do
    page = render_status(sessions: [Tmux::SessionInfo.new("ob", 1, 0, Time.current, Time.current, "/x")],
      tproj: [TprojProject.new("key" => "overbee", "session" => "ob", "dir" => "/src/overbee", "exists" => true)])

    expect(page.at_css("li.list-row .font-medium").text).to eq("overbee")
    expect(page.at_css("li.list-row form")["action"]).to eq("/hosts/local/sessions/ob")
  end

  it "leaves Kill, and Editor without an editor, off an inactive project" do
    allow(Editor).to receive(:available?).and_return(false)
    row = render_status(sessions: [], tproj: [tproj("app")]).at_css("li.list-row")

    expect(row.css("nav.join > .btn").map { |tool| tool["title"] }).to eq(%w[Project rbbot Terminal])
    expect(row.at_css("form")).to be_nil
  end

  it "leaves Terminal off a project that can't be launched" do
    allow(Editor).to receive(:available?).and_return(false)
    host.projects.create!(key: "box", directory: "/src/box", accessed_at: 1.hour.ago)
    row = render_status(sessions: [], tproj: [tproj("box", distrobox: "fedora")]).at_css("li.list-row")

    expect(row.css("nav.join > .btn").map { |tool| tool["title"] }).to eq(%w[Project rbbot])
  end

  it "opens a project's terminal or editor, in its row and under More projects, as the device chose" do
    allow(Editor).to receive(:available?).and_return(true)
    projects = %w[a b c d e f].map { |key| tproj(key) }

    links = ->(action) do
      page = render_status(sessions: [session], tproj: projects, project_action: action)
      rows = page.css("li.list-row > a").to_h { |link| [link.at_css(".font-medium").text, link["href"]] }
      rows.merge(page.css("details a").to_h { |link| [link.text, link["href"]] })
    end

    expect(links.call("terminal")).to include("work" => "/hosts/local/projects/work/terminal/new", "f" => "/hosts/local/projects/f/terminal/new")
    expect(links.call("editor")).to include("work" => "/hosts/local/projects/work/editor", "f" => "/hosts/local/projects/f/editor")
    expect(links.call("rbbot")).to include("work" => "/hosts/local/projects/work/chats/new", "f" => "/hosts/local/projects/f/chats/new")
    expect(links.call("home")).to include("work" => "/hosts/local/projects/work", "f" => "/hosts/local/projects/f")
    expect(links.call("terminal").size).to eq(7)
  end

  it "opens a project's page instead of a terminal it can't have, or an editor overbee doesn't" do
    allow(Editor).to receive(:available?).and_return(false)
    host.projects.create!(key: "box", directory: "/src/box", accessed_at: 1.hour.ago)
    row = ->(action) { render_status(sessions: [], tproj: [tproj("box", distrobox: "fedora")], project_action: action).at_css("li.list-row > a")["href"] }

    expect(row.call("terminal")).to eq("/hosts/local/projects/box")
    expect(row.call("editor")).to eq("/hosts/local/projects/box")
  end

  it "says when an online host has no projects" do
    page = render_status(sessions: [])
    expect(page.at_css("li.list-row").text).to eq("No projects")
  end

  it "shows an offline host with no projects" do
    page = render_status(sessions: nil)

    expect(page.text).to include("offline")
    expect(page.at_css(".status")["class"]).to include("status-neutral")
    expect(page.css("li.list-row, details")).to be_empty
  end

  it "folds away the inactive projects it doesn't list, launchable first, linking to their pages" do
    projects = %w[a b c d e f].map { |key| tproj(key) } + [tproj("box", distrobox: "fedora"), tproj("gone", exists: false)]
    page = render_status(sessions: [], tproj: projects)

    expect(page.css("li.list-row").size).to eq(5)
    expect(page.at_css("details.collapse summary").text).to eq("More projects (3)")
    links = page.css("details a")
    expect(links.map(&:text).last(2)).to eq(%w[box gone])
    expect(links.map { |link| link["href"] }).to all(start_with("/hosts/local/projects/"))
    expect(page.css("li.list-row .font-medium, details a").map(&:text).sort).to eq(%w[a b box c d e f gone])
  end
end
