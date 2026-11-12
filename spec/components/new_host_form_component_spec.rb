require "rails_helper"

RSpec.describe NewHostFormComponent, type: :component do
  it "opens a popover anchored to its button, with the form that adds a machine" do
    page = render_inline(described_class.new)

    button = page.at_css("button[popovertarget=new-host]")
    popover = page.at_css("[popover]#new-host")
    expect(button.text.strip).to be_empty
    expect(button.at_css("svg[aria-hidden=true]")).to be_present
    expect(%w(aria-label title).map { |attribute| button[attribute] }).to eq(["Add machine"] * 2)
    expect(popover["style"]).to include("position-anchor: --new-host")
    expect(popover.at_css("form")["action"]).to eq("/hosts")
    expect(popover.css("input[type=text]").map { |input| input["name"] }).to eq(%w(host[name] host[ssh]))
  end

  it "checks names and SSH targets in the browser as the model does" do
    { NewHostFormComponent::NAME_PATTERN => %w(frix my-box.lan a_1), NewHostFormComponent::SSH_PATTERN => %w(frix carl@frix c.z@box-1.lan) }.each do |pattern, good|
      good.each { |value| expect(value).to match(/\A(?:#{pattern})\z/) }
      %w(-x ../x a/b).each { |value| expect(value).not_to match(/\A(?:#{pattern})\z/) }
    end
  end
end
