require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "the public URL share links start with", type: :request do
  def field
    get "/settings"
    Nokogiri::HTML(response.body).at_css("#sharing input[name=url]")
  end

  before { sign_in }

  it "is saved without a trailing slash, shown, and forgotten when saved blank" do
    expect(field["value"]).to be_nil

    patch "/public_url", params: {url: " https://overbee.example.com/ "}
    expect(response).to redirect_to("/settings#sharing")
    expect(flash[:notice]).to eq("Share links start with https://overbee.example.com.")
    expect(Setting.public_url).to eq("https://overbee.example.com")
    expect(field["value"]).to eq("https://overbee.example.com")

    patch "/public_url", params: {url: ""}
    expect(flash[:notice]).to eq("Share links start with the address you're at.")
    expect(Setting.public_url).to be_nil
  end

  it "isn't saved unless it's an http or https URL" do
    patch "/public_url", params: {url: "ftp://overbee.example.com"}
    expect(flash[:alert]).to eq("ftp://overbee.example.com isn't an http or https URL.")
    patch "/public_url", params: {url: "not a url"}
    expect(flash[:alert]).to eq("not a url isn't a URL.")
    expect(Setting.public_url).to be_nil
  end
end
