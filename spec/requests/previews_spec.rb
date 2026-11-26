require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "the button gallery", type: :request do
  it "needs signing in" do
    get "/preview/buttons"
    expect(response).to redirect_to("/sign_in")
  end

  it "shows each example beside its own markup" do
    sign_in
    get "/preview/buttons"
    expect(response).to have_http_status(:ok)

    page = Nokogiri::HTML(response.body)
    pill_join = page.css("main h3").find { it.text == "Pill join" }.ancestors(".card").first
    rendered = pill_join.css(".join > .btn").map(&:text)
    code = Nokogiri::HTML.fragment(pill_join.at_css("pre code").text)
    expect(rendered).to eq(%w[Day Week Month])
    expect(code.css(".join > .btn").map(&:text)).to eq(rendered)
    expect(code.at_css(".btn")["class"]).to include("rounded-l-full")
  end
end
