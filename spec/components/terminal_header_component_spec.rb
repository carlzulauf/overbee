require "rails_helper"

RSpec.describe TerminalHeaderComponent, type: :component do
  it "gives the terminal controller the header and its double-click to full screen" do
    host = Host.new(name: "nax")
    page = render_inline(described_class.new(host: host, session: "main"))

    header = page.at_css("header")
    expect(header["data-terminal-target"]).to eq("header")
    expect(header["data-action"]).to eq("dblclick->terminal#headerDoubleClick")
    expect(page.at_css("button[aria-label='Menu']")["data-action"]).to eq("terminal#openMenu")
  end
end
