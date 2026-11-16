require "rails_helper"

RSpec.describe TerminalLinksComponent, type: :component do
  let(:host) { hosts(:local) }
  let(:project) { Project.new(host: host, key: "overbee", directory: "/src/overbee") }

  it "links to the project's editor, with the code icon, and its rbbot, with the logo in one color" do
    allow(Editor).to receive(:available?).and_return(true)
    page = render_inline(described_class.new(host: host, project: project))

    links = page.css("a.btn")
    expect(links.map { |link| [link.text.squish, link["href"]] })
      .to eq([["Editor", "/hosts/local/projects/overbee/editor"], ["rbbot", "/hosts/local/projects/overbee"]])
    expect(links.map { |link| link["data-turbo"] }).to eq(%w(false false))
    expect(links[0].at_css("svg path")["d"]).to start_with("M17.25 6.75")
    logo = links[1].at_css("svg")
    expect(logo["aria-hidden"]).to eq("true")
    expect(logo["fill"]).to eq("currentColor")
  end

  it "leaves the editor out without the editor package" do
    allow(Editor).to receive(:available?).and_return(false)
    page = render_inline(described_class.new(host: host, project: project))
    expect(page.css("a").map { |link| link.text.squish }).to eq(%w(rbbot))
  end

  it "has nothing without a project" do
    page = render_inline(described_class.new(host: host, project: nil))
    expect(page.to_html).to be_empty
  end
end
