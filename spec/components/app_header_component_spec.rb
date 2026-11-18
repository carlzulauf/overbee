require "rails_helper"

RSpec.describe AppHeaderComponent, type: :component do
  let(:user) { User.new(name: "Carl Zulauf") }

  def header(**options)
    render_inline(described_class.new(user:, emulator: Emulator.pick(nil, nil), theme: nil, **options))
  end

  it "has the bee and Overbee by default, both linking home" do
    page = header

    expect(page.at_css("a.btn").text).to eq("Overbee")
    logo = page.at_css("a[aria-label=Overbee]")
    expect(logo["href"]).to eq("/")
    expect(logo.at_css("svg[aria-hidden=true]").to_html).to include("--bee-outer")
    expect(page.at_css(".avatar span").text).to eq("CZ")
  end

  it "picks what clicking a project opens, rbbot by default, with Editor only where there's an editor" do
    allow(Editor).to receive(:available?).and_return(true)
    picker = header.at_css("[aria-label='Projects open in']")
    expect(picker.css("button").map { |button| [button.text, button["value"]] }).to eq([%w(rbbot rbbot), %w(Terminal terminal), %w(Editor editor)])
    expect(picker.at_css("[aria-pressed=true]")["value"]).to eq("rbbot")
    expect(picker.ancestors("form").first["action"]).to eq("/project_action")

    expect(header(project_action: "terminal").at_css("[aria-label='Projects open in'] [aria-pressed=true]")["value"]).to eq("terminal")

    allow(Editor).to receive(:available?).and_return(false)
    expect(header.css("[aria-label='Projects open in'] button").map(&:text)).to eq(%w(rbbot Terminal))
  end

  it "takes another logo and title" do
    page = header(logo: :rbbot, title: "rbbot")

    expect(page.at_css("a.btn").text).to eq("rbbot")
    logo = page.at_css("a[aria-label=rbbot]")
    expect(logo["href"]).to eq("/")
    expect(logo.at_css("svg title").text).to eq("Robot frog")
  end
end
