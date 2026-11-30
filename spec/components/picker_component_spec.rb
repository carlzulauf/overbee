require "rails_helper"

RSpec.describe PickerComponent, type: :component do
  it "submits the chosen value as id, marking the current one" do
    page = render_inline(described_class.new(url: "/theme", label: "Theme",
      choices: [["Auto", "auto"], ["Light", "light"], ["Dark", "dark"]], current: "dark"))

    expect(page.at_css("form")["action"]).to eq("/theme")
    expect(page.at_css("input[name=_method]")["value"]).to eq("patch")
    expect(page.at_css(".join")["aria-label"]).to eq("Theme")
    buttons = page.css(".join button[name=id]")
    expect(buttons.map { |button| [button.text, button["value"]] }).to eq([%w[Auto auto], %w[Light light], %w[Dark dark]])
    expect(buttons.select { |button| button["aria-pressed"] == "true" }.map { |button| button["value"] }).to eq(%w[dark])
  end

  it "is a pill, the others soft, when asked" do
    page = render_inline(described_class.new(url: "/emulator", label: "Terminal emulator",
      choices: [["A", "a"], ["B", "b"]], current: "a", pill: true))

    expect(page.at_css("[role=group]")["class"]).to eq(PickerComponent::PILL)
    expect(page.at_css("button[value=a]")["class"]).to include("btn-primary")
    expect(page.at_css("button[value=b]")["class"]).to include("btn-soft")
  end
end
