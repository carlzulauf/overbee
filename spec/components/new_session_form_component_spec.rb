require "rails_helper"

RSpec.describe NewSessionFormComponent, type: :component do
  it "opens a popover anchored to an icon button named only by its label and title" do
    page = render_inline(described_class.new(hosts: Host.all))

    button = page.at_css("button[popovertarget=new-session]")
    expect(button.text.strip).to be_empty
    expect(%w[aria-label title].map { |attribute| button[attribute] }).to eq(["New session"] * 2)
    expect(page.at_css("[popover]#new-session")["style"]).to include("position-anchor: --new-session")
    expect(page.at_css("[popover]#new-session form")["action"]).to eq("/sessions")
  end

  it "offers a choice of hosts when there are several" do
    page = render_inline(described_class.new(hosts: Host.all))

    expect(page.at_css("form")["action"]).to eq("/sessions")
    expect(page.css("select[name=host_name] option").map(&:text)).to eq(%w[local remote])
    expect(page.css("label").map(&:text)).to eq(%w[Host Name Directory])
  end

  it "fixes the host when there's only one" do
    page = render_inline(described_class.new(hosts: Host.all.first(1)))

    expect(page.css("select")).to be_empty
    expect(page.at_css("input[type=hidden][name=host_name]")["value"]).to eq("local")
    expect(page.css("input.input").map { |input| input["name"] }).to eq(%w[session_name directory])
  end
end
