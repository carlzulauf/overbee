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

  it "has a saved chat's ID after the host, set apart by a space" do
    page = render_inline(described_class.new(project:, chat_id: 75))
    expect(page.at_css("header h1").text.squish).to eq("overbee@local #75")
    expect(page.at_css("header h1 span[title='Chat ID']").text).to eq("#75")
    expect(render_inline(described_class.new(project:)).at_css("header h1 span[title='Chat ID']")).to be_nil
  end

  it "links the project's name to its landing page" do
    project.save!
    link = render_inline(described_class.new(project:)).at_css("header h1 a")
    expect(link.text).to eq("overbee")
    expect(link["href"]).to eq("/hosts/#{project.host.to_param}/projects/#{project.to_param}")
  end

  it "has the tools, rbbot active, leaving out Editor without an editor" do
    page = render_inline(described_class.new(project:))
    expect(page.css("header nav.join a").map { |link| link["title"] }).to eq(%w[Project rbbot Terminal])
    expect(page.at_css("header nav.join a[aria-current=page]")["title"]).to eq("rbbot")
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

  it "puts the sidebar in a drawer, beside the chat from lg up, with a button to show or hide it" do
    page = render_inline(described_class.new(project:)) { |component| component.with_sidebar { "the chats" } }
    drawer = page.at_css(".drawer")
    expect(drawer["class"]).to include("lg:drawer-open")
    expect(drawer["data-controller"]).to eq("sidebar")
    expect(drawer.at_css(".drawer-side").text).to include("the chats")
    expect(page.at_css("header button[data-action='sidebar#toggle']")).to be_present

    page = render_inline(described_class.new(project:))
    expect(page.at_css(".drawer")["class"]).not_to include("lg:drawer-open")
    expect(page.at_css("header button")).to be_nil
  end

  it "takes the chat's menu at the end of its header" do
    page = render_inline(described_class.new(project:)) { |component| component.with_menu { "the menu" } }
    expect(page.at_css("header").text).to include("the menu")
  end
end
