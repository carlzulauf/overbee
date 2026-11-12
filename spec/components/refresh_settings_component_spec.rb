require "rails_helper"

RSpec.describe RefreshSettingsComponent, type: :component do
  it "wires a toggle, slider and number field to the named controller, off at 20 of 5 to 300 seconds" do
    page = render_inline(described_class.new(controller: "poll", name: "nax"))

    toggle = page.at_css("input[type=checkbox].toggle")
    expect(toggle["data-poll-target"]).to eq("toggle")
    expect(toggle["data-action"]).to eq("change->poll#changed")
    expect(toggle["aria-label"]).to eq("Auto-refresh nax")
    expect(toggle["checked"]).to be_nil

    seconds = page.css("input[type=range], input[type=number]")
    expect(seconds.map { |input| input["data-poll-target"] }).to eq(%w(range number))
    expect(seconds.map { |input| %w(value min max).map { |attribute| input[attribute] } }.uniq).to eq([%w(20 5 300)])
    expect(seconds.map { |input| input["data-action"] }.uniq).to eq(["input->poll#mirror change->poll#changed"])
  end
end
