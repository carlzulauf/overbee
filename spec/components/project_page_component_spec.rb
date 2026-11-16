require "rails_helper"

RSpec.describe ProjectPageComponent, type: :component do
  let(:project) { hosts(:local).projects.build(key: "overbee", directory: "/src/overbee") }

  before { allow(Editor).to receive(:available?).and_return(false) }

  it "has the project's name, with its host only when there are several, and its directory" do
    page = render_inline(described_class.new(project:))
    expect(page.at_css("header h1").text.squish).to eq("overbee@local")
    expect(page.at_css("header p").text).to eq("/src/overbee")

    hosts(:remote).update!(enabled: false)
    expect(render_inline(described_class.new(project:)).at_css("header h1").text.squish).to eq("overbee")
  end

  it "leaves out Editor without an editor" do
    page = render_inline(described_class.new(project:))
    expect(page.css("header a").map(&:text)).to eq(%w(Terminal))
  end

  it "holds a place for the chat, and takes one" do
    expect(render_inline(described_class.new(project:)).at_css("#project-chat").text).to include("Chats with rbbot")

    page = render_inline(described_class.new(project:)) do |component|
      component.with_chat { "the chat" }
      component.with_sidebar { "the chats" }
    end
    expect(page.at_css("#project-chat").text.strip).to eq("the chat")
    expect(page.text).to include("the chats")
  end
end
