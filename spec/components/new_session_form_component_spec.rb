require "rails_helper"

RSpec.describe NewSessionFormComponent, type: :component do
  it "offers a choice of hosts when there are several" do
    page = render_inline(described_class.new(hosts: Host.all))

    expect(page.at_css("form")["action"]).to eq("/sessions")
    expect(page.css("select[name=host_name] option").map(&:text)).to eq(%w(local remote))
    expect(page.css("label").map(&:text)).to eq(%w(Host Name Directory))
  end

  it "fixes the host when there's only one" do
    page = render_inline(described_class.new(hosts: Host.all.first(1)))

    expect(page.css("select")).to be_empty
    expect(page.at_css("input[type=hidden][name=host_name]")["value"]).to eq("local")
    expect(page.css("input.input").map { |input| input["name"] }).to eq(%w(session_name directory))
  end
end
