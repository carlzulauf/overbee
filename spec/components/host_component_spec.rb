require "rails_helper"

RSpec.describe HostComponent, type: :component do
  let(:host) { hosts(:local) }
  let(:session) { Tmux::SessionInfo.new("work", 2, 1, 5.minutes.ago, 1.day.ago, "/tmp") }
  let(:windows) { { "work" => [Tmux::WindowInfo.new("work", 1, true, "waiting", "claude")] } }

  def project(key, exists: true, distrobox: nil)
    TprojProject.new("key" => key, "dir" => "/src/#{key}", "exists" => exists, "distrobox" => distrobox)
  end

  def status(sessions:, windows: {}, projects: [])
    DashboardController::HostStatus.new(host, sessions, windows, projects)
  end

  it "lists an online host's sessions inside its frame, linking each to its terminal" do
    page = render_inline(described_class.new(status: status(sessions: [session], windows: windows)))

    expect(page.at_css("turbo-frame#host_local")["src"]).to be_nil
    expect(page.at_css(".status")["class"]).to include("status-success")
    row = page.at_css("ul.list li.list-row")
    expect(row.at_css("a")["href"]).to eq("/hosts/local/sessions/work")
    expect(row.text).to include("work", "2 windows · 1 attached", "? claude")
  end

  it "puts View and Kill, each with an icon, in a menu behind a ⋮ button on each session" do
    allow(Editor).to receive(:available?).and_return(false)
    row = render_inline(described_class.new(status: status(sessions: [session]))).at_css("li.list-row")

    toggle = row.at_css("button[popovertarget]")
    expect(toggle["aria-label"]).to eq("Actions for work")
    menu = row.at_css("ul.menu[popover]")
    expect(menu["id"]).to eq(toggle["popovertarget"]).and match(/\A[\w-]+\z/)
    items = menu.css("li > a, li > button")
    expect(items.map { |item| item.text.strip }).to eq(%w(View Kill))
    expect(items.map { |item| item.at_css("svg[aria-hidden=true]") }).to all(be_present)
    expect(items.first["href"]).to eq("/hosts/local/sessions/work")

    form = row.at_css("form##{items.last["form"]}")
    expect(form["action"]).to eq("/hosts/local/sessions/work")
    expect(form.at_css("input[name=_method]")["value"]).to eq("delete")
    expect(form["data-turbo-confirm"]).to eq("Kill work on local?")
  end

  it "adds Editor to the menu when there's an editor to open" do
    allow(Editor).to receive(:available?).and_return(true)
    menu = render_inline(described_class.new(status: status(sessions: [session]))).at_css("ul.menu[popover]")

    items = menu.css("li > a, li > button")
    expect(items.map { |item| item.text.strip }).to eq(%w(View Editor Kill))
    expect(items[1]["href"]).to eq("/hosts/local/sessions/work/editor")
    expect(items[1].at_css("svg[aria-hidden=true]")).to be_present
  end

  it "says when an online host has no sessions" do
    page = render_inline(described_class.new(status: status(sessions: [])))
    expect(page.at_css("li.list-row").text).to eq("No tmux sessions")
  end

  it "shows an offline host with no sessions or projects" do
    page = render_inline(described_class.new(status: status(sessions: nil)))

    expect(page.text).to include("offline")
    expect(page.at_css(".status")["class"]).to include("status-neutral")
    expect(page.css("li.list-row, details")).to be_empty
  end

  it "puts launchable projects first, and disables the rest" do
    projects = [project("box", distrobox: "fedora"), project("app"), project("gone", exists: false)]
    page = render_inline(described_class.new(status: status(sessions: [], projects: projects)))

    expect(page.at_css("details.collapse summary").text).to eq("Projects (1)")
    buttons = page.css("details button")
    expect(buttons.map(&:text)).to eq(%w(app box gone))
    expect(buttons.map { |button| button.key?("disabled") }).to eq([false, true, true])
  end
end
