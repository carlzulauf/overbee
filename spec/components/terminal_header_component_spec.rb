require "rails_helper"

RSpec.describe TerminalHeaderComponent, type: :component do
  it "gives the terminal controller the header and its double-click to full screen" do
    host = Host.new(name: "nax")
    page = render_inline(described_class.new(host: host, session: "main"))

    header = page.at_css("header")
    expect(header["data-terminal-target"]).to eq("header")
    expect(header["data-action"]).to eq("dblclick->terminal#headerDoubleClick")
    expect(page.css("button[aria-label='Menu']").map { |button| button["data-action"] }).to eq(%w[terminal#openMenu terminal#openMenu])
  end

  it "puts the project's tools between back and the status, Terminal active" do
    host = hosts(:local)
    project = Project.new(host: host, key: "overbee", directory: "/src/overbee")
    allow(project).to receive(:terminal?).and_return(true)
    page = render_inline(described_class.new(host: host, session: "overbee", project: project))

    header = page.at_css("header").element_children
    expect(header.map(&:name).first(3)).to eq(%w[a nav span])
    expect(header[1].at_css("[aria-current=page]")["title"]).to eq("Terminal")
  end

  it "floats a second menu button outside the header, hidden until full screen" do
    page = render_inline(described_class.new(host: Host.new(name: "nax"), session: "main"))

    floating = page.at_css("[data-terminal-target='floatingMenu']")
    expect(floating.ancestors("header")).to be_empty
    expect(floating["hidden"]).not_to be_nil
    expect(floating["class"].split).to include("opacity-0", "pointer-events-none", "transition-opacity")
  end
end
