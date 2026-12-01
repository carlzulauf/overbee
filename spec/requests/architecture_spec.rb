require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "the architecture page", type: :request do
  it "is public, and linked from the sign-in page" do
    get "/architecture"
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).css(".navbar a[href='/sign_in']").text).to eq("Sign in")

    get "/sign_in"
    page = Nokogiri::HTML(response.body)
    expect(page.css("footer a[href='/architecture']").text).to eq("Architecture")
    expect(page.css("a.btn[href='https://github.com/carlzulauf/overbee']").text).to eq("Run Your Own")
  end

  it "has every chapter, each in the contents" do
    sign_in
    get "/architecture"
    expect(response).to have_http_status(:ok)

    page = Nokogiri::HTML(response.body)
    chapters = page.css(".arch-chapter").map { it["id"] }
    expect(chapters).to eq(ArchitectureController::CHAPTERS.map(&:first))
    expect(page.css(".arch-toc a").map { it["href"] }).to eq(chapters.map { "##{it}" })
  end

  it "links only to chapters that are there" do
    sign_in
    get "/architecture"

    page = Nokogiri::HTML(response.body)
    anchors = page.css("a[href^='#']").map { it["href"].delete_prefix("#") }.uniq
    expect(anchors - page.css("[id]").map { it["id"] }).to be_empty
  end

  it "gives each stepper a caption for every dot" do
    sign_in
    get "/architecture"

    page = Nokogiri::HTML(response.body)
    steppers = page.css("[data-controller~='architecture-stepper']")
    expect(steppers.size).to be >= 5
    steppers.each do |stepper|
      captions = stepper.css("[data-architecture-stepper-target='caption']").size
      expect(stepper.css("[data-architecture-stepper-target='dot']").size).to eq(captions)
      lit = stepper.css("[data-steps]").flat_map { it["data-steps"].split.map(&:to_i) }
      shown = stepper.css("[data-from]").map { it["data-from"].to_i }
      expect((lit + shown).uniq.sort).to all(be_between(1, captions))
    end
  end

  it "opens links out in a new tab" do
    sign_in
    get "/architecture"

    page = Nokogiri::HTML(response.body)
    external = page.css("a[href^='http']")
    expect(external).not_to be_empty
    expect(external.map { it["target"] }.uniq).to eq(["_blank"])
  end

  it "is in the footer of the dashboard and settings, and nowhere else" do
    sign_in
    ["/", "/settings"].each do |path|
      get path
      expect(Nokogiri::HTML(response.body).css("footer a[href='/architecture']").text).to eq("Architecture")
    end

    get "/models"
    expect(Nokogiri::HTML(response.body).css("footer")).to be_empty
  end
end
