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

RSpec.describe "the input gallery", type: :request do
  it "needs signing in" do
    get "/preview/inputs"
    expect(response).to redirect_to("/sign_in")
  end

  it "shows inputs, and inputs joined with buttons, beside their markup" do
    sign_in
    get "/preview/inputs"
    expect(response).to have_http_status(:ok)

    page = Nokogiri::HTML(response.body)
    expect(page.css("main section").map { it["id"] }).to eq(%w[text adorned fieldsets selects choices ranges grouped])
    copy_field = page.css("main h3").find { it.text == "Copy field" }.ancestors(".card").first
    expect(copy_field.css(".join > .input, .join > .btn").map(&:name)).to eq(%w[input button])
    code = Nokogiri::HTML.fragment(copy_field.at_css("pre code").text)
    expect(code.css(".join > .join-item").size).to eq(2)
  end
end

RSpec.describe "the notification preview", type: :request do
  it "needs signing in" do
    get "/preview/notifications"
    expect(response).to redirect_to("/sign_in")
  end

  it "appends a toast with a turbo stream" do
    sign_in
    get "/preview/notifications"
    expect(Nokogiri::HTML(response.body).at_css("#toasts")).to be_present

    post "/preview/notifications", params: {kind: "alert"}, as: :turbo_stream
    stream = Nokogiri::HTML(response.body).at_css("turbo-stream[action=append][target=toasts]")
    expect(stream.at_css("[role=alert][data-controller=toast]").text).to include("A sample alert")
  end

  it "shows a toast on the next page, after a redirect" do
    sign_in
    post "/preview/notifications", params: {kind: "notice"}
    expect(response).to redirect_to("/preview/notifications")
    follow_redirect!
    expect(Nokogiri::HTML(response.body).at_css("#toasts [role=status]").text).to include("A sample notice")
  end
end
