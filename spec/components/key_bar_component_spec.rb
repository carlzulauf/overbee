require "rails_helper"

RSpec.describe KeyBarComponent, type: :component do
  it "gives the terminal controller the targets and params it reads" do
    page = render_inline(described_class.new)

    expect(page.at_css(".key-bar")["data-terminal-target"]).to eq("keybar")
    buttons = page.css("button.btn")
    expect(buttons.map(&:text).first(5)).to eq(%w(Esc Ctrl Alt Tab `))
    expect(buttons.filter_map { |button| button["data-terminal-target"] }).to eq(%w(ctrl alt paste))
    expect(buttons.filter_map { |button| button["data-terminal-key-param"] }).to eq(%w(esc tab prefix left up down right pgup pgdn))
    expect(page.at_css("button[aria-label='Toggle keyboard']")["data-action"]).to eq("terminal#toggleKeyboard")
  end
end
