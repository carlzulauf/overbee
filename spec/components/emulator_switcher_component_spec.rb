require "rails_helper"

RSpec.describe EmulatorSwitcherComponent, type: :component do
  it "submits the chosen emulator's id, marking the current one" do
    current = Emulator.all.last
    page = render_inline(described_class.new(current: current))

    expect(page.at_css("form")["action"]).to eq("/emulator")
    expect(page.at_css("input[name=_method]")["value"]).to eq("patch")
    buttons = page.css(".join button[name=id]")
    expect(buttons.map { |button| button["value"] }).to eq(Emulator.all.map(&:id))
    expect(buttons.select { |button| button["aria-pressed"] == "true" }.map { |button| button["value"] }).to eq([current.id])
  end
end
