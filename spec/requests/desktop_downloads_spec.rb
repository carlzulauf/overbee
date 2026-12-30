require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "the desktop app's downloads", type: :request do
  it "has a button in the strip, hidden till the app says there are downloads" do
    sign_in
    get "/desktop/tabs"
    button = Nokogiri::HTML(response.body).at_css('[data-desktop-tabs-target="downloads"]')
    expect(button).to be_present
    expect(button["inert"]).not_to be_nil
    expect(button.at_css('[data-action="desktop-tabs#toggleDownloads"]')).to be_present
    expect(button.at_css('[data-desktop-tabs-target="downloadsPie"]')).to be_present
  end

  it "puts the button between Full screen and the ×" do
    sign_in
    get "/desktop/tabs"
    actions = Nokogiri::HTML(response.body).css("[data-action]").map { it["data-action"] }
    full_screen = actions.index("desktop-tabs#fullscreen")
    expect(actions.index("desktop-tabs#toggleDownloads")).to eq(full_screen + 1)
    expect(actions.index("desktop-tabs#quit")).to eq(full_screen + 2)
  end

  it "lists them on a page of its own, which the app fills in" do
    sign_in
    get "/desktop/downloads"
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('[data-controller="desktop-downloads"]')).to be_present
    expect(page.at_css('[data-action="desktop-downloads#dismissAll"]').text).to eq("Dismiss all")
    expect(page.css('[data-desktop-downloads-target="icon"]').map { it["data-icon"] }).to eq(%w[file folder close])
  end

  it "doesn't list them signed out" do
    get "/desktop/downloads"
    expect(response).to have_http_status(:redirect)
  end
end
