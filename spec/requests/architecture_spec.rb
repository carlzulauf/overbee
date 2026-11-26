require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "the architecture page", type: :request do
  let(:page) { Nokogiri::HTML(response.body) }

  it "needs signing in" do
    get "/architecture"
    expect(response).to redirect_to("/sign_in")
  end

  context "signed in" do
    before do
      sign_in
      get "/architecture"
    end

    it "has a section for each of its contents, in order" do
      expect(response).to have_http_status(:ok)
      ids = ArchitectureController::SECTIONS.map(&:first)
      expect(page.css("main > section[id]").map { it["id"] }).to eq(ids)
      expect(page.css("nav[aria-label=Sections] a").map { it["href"] }).to eq(ids.map { "##{it}" })
    end

    it "links each box on the map to a section that's there" do
      links = page.css("svg[aria-labelledby='map-title map-desc'] a")
      targets = links.map { it["xlink:href"] }
      expect(targets.size).to eq(links.size)
      expect(targets).to all(start_with("#"))
      # Turbo trips on an SVG link's href, which isn't a string
      expect(links.map { it["href"] }).to all(be_nil)
      targets.each { |href| expect(page.at_css(href)).to be_present, "#{href} has no section" }
    end

    it "gives each flow chart a caption for every step its parts light" do
      charts = page.css("[data-controller=flow]")
      expect(charts.size).to be >= 8
      charts.each do |chart|
        captions = chart.css("[data-flow-target=caption]").size
        steps = chart.css("[data-flow-target=part]").flat_map { it["data-flow-steps"].split.map(&:to_i) }.uniq
        expect(steps.max).to be <= captions
        expect((1..captions).to_a - steps).to be_empty, "a step lights nothing"
      end
    end

    it "sends every packet along a path that's there" do
      page.css("mpath").each do |mpath|
        expect(page.at_css(mpath["href"])).to be_present, "#{mpath["href"]} isn't on the page"
      end
    end

    it "points every arrowhead at a marker that's there" do
      markers = page.css("[marker-end], [marker-start]").flat_map { [it["marker-end"], it["marker-start"]] }.compact.uniq
      markers.each { |marker| expect(page.at_css(marker[/#[\w-]+/])).to be_present }
    end

    it "has no id twice" do
      ids = page.css("[id]").map { it["id"] }
      expect(ids.tally.select { |_, count| count > 1 }.keys).to be_empty
    end

    it "opens links out in a new tab, without an opener" do
      outbound = page.css("a[href^='http']")
      expect(outbound.size).to be > 40
      outbound.each do |link|
        expect(link["target"]).to eq("_blank")
        expect(link["rel"]).to include("noopener")
      end
    end

    it "highlights its code as the chat does" do
      expect(page.css("pre.highlight").size).to be >= 8
      expect(page.at_css("pre.highlight .k")).to be_present
    end
  end

  it "is in the account menu" do
    sign_in
    get "/settings"
    expect(page.at_css("#account-menu a[href='/architecture']").text).to eq("Architecture")
  end
end
