require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "trusted media", type: :request do
  def domains_listed
    get "/settings"
    Nokogiri::HTML(response.body).css("#trusted-media li .font-mono").map(&:text)
  end

  it "lists the trusted domains in settings, to add to and remove from" do
    sign_in
    TrustedMediaHost.create!(domain: "mrks.io")
    expect(domains_listed).to eq(["mrks.io"])

    post "/settings/trusted-media", params: {domain: "https://i.imgur.com/a.png"}
    expect(response).to redirect_to("/settings#trusted-media")
    expect(flash[:notice]).to eq("Media from i.imgur.com loads by itself.")
    expect(domains_listed).to eq(%w[i.imgur.com mrks.io])

    delete "/settings/trusted-media/#{TrustedMediaHost.find_by!(domain: "mrks.io").id}"
    expect(flash[:notice]).to eq("Media from mrks.io waits for a click.")
    expect(domains_listed).to eq(%w[i.imgur.com])
  end

  it "says why it won't trust something" do
    sign_in
    post "/settings/trusted-media", params: {domain: "nax"}
    expect(flash[:alert]).to eq("Domain isn't a domain, like example.com")
    expect(TrustedMediaHost.count).to eq(0)
  end

  it "requires signing in to change" do
    post "/settings/trusted-media", params: {domain: "evil.test"}
    expect(response).to redirect_to(sign_in_url)
    expect(TrustedMediaHost.count).to eq(0)
  end
end
