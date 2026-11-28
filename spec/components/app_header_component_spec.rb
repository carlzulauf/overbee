require "rails_helper"

RSpec.describe AppHeaderComponent, type: :component do
  let(:user) { User.new(name: "Carl Zulauf") }

  def header(**options)
    render_inline(described_class.new(user:, theme: nil, **options))
  end

  it "has the bee and Overbee by default, both linking home" do
    page = header

    expect(page.at_css("a.btn").text).to eq("Overbee")
    logo = page.at_css("a[aria-label=Overbee]")
    expect(logo["href"]).to eq("/")
    expect(logo.at_css("svg[aria-hidden=true]").to_html).to include("--bee-outer")
    expect(page.at_css(".avatar span").text).to eq("CZ")
  end

  it "links to settings, where what projects open in is picked" do
    page = header

    expect(page.at_css("a[href='/settings']").text).to eq("Settings")
    expect(page.at_css("[aria-label='Projects open in']")).to be_nil
  end

  it "takes another logo and title" do
    page = header(logo: :rbbot, title: "rbbot")

    expect(page.at_css("a.btn").text).to eq("rbbot")
    logo = page.at_css("a[aria-label=rbbot]")
    expect(logo["href"]).to eq("/")
    expect(logo.at_css("svg title").text).to eq("Robot frog")
  end

  it "links the logo and title where a page says" do
    page = header(logo: :rbbot, title: "rbbot", href: "/hosts/frix/projects/overbee/chats/new")

    expect(page.at_css("a.btn")["href"]).to eq("/hosts/frix/projects/overbee/chats/new")
    expect(page.at_css("a[aria-label=rbbot]")["href"]).to eq("/hosts/frix/projects/overbee/chats/new")
  end

  it "can send the logo somewhere of its own, under its own name" do
    page = header(logo: :project, logo_label: "overbee", logo_href: "/hosts/frix/projects/overbee")

    expect(page.at_css("a.btn").text).to eq("Overbee")
    expect(page.at_css("a.btn")["href"]).to eq("/")
    expect(page.at_css("a[aria-label=overbee]")["href"]).to eq("/hosts/frix/projects/overbee")
  end
end
