require "rails_helper"

RSpec.describe ToolSwitcherComponent, type: :component do
  let(:host) { Host.new(name: "nax") }
  let(:project) { Project.new(host: host, key: "overbee", directory: "/src/overbee").tap { allow(it).to receive(:terminal?).and_return(true) } }

  def in_desktop_app
    vc_test_request.headers["User-Agent"] = "Mozilla/5.0 AppleWebKit/605.1.15 OverbeeDesktop/1"
  end

  it "is a tool's way to the others in a browser" do
    expect(render_inline(described_class.new(host: host, project: project, current: :terminal)).css("nav[aria-label=Tools] a").size).to be >= 2
  end

  it "leaves a tool's pill to the desktop app's tab strip, but not the dashboard's rows" do
    in_desktop_app
    expect(render_inline(described_class.new(host: host, project: project, current: :terminal)).css("nav")).to be_empty
    expect(render_inline(described_class.new(host: host, project: project)).css("nav[aria-label=Tools] a").size).to be >= 2
  end
end
