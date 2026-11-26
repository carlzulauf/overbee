require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "signing the rbbot CLI in", type: :request do
  def page = Nokogiri::HTML(response.body)
  def json = JSON.parse(response.body)

  def start(machine: "frix")
    post "/cli/logins", params: { machine: machine }, as: :json
    json
  end

  def poll(secret)
    post "/cli/logins/token", params: { secret: secret }, as: :json
  end

  it "starts a login signed out, with a code to check, a secret to poll with, and the page to approve it at" do
    login = start
    expect(response).to have_http_status(:created)
    expect(login["code"]).to match(/\A[A-Z]{4}-[A-Z]{4}\z/)
    expect(login).to include("url" => "http://www.example.com/cli/logins/#{login["code"]}", "interval" => 2, "expires_in" => 600)
    poll(login["secret"])
    expect(response).to have_http_status(:accepted)
    expect(json).to eq("status" => "pending")
  end

  it "gives the CLI a token, once, after I approve the code, signed in" do
    login = start
    get login["url"]
    expect(response).to redirect_to(sign_in_url)
    sign_in
    expect(response).to redirect_to("/cli/logins/#{login["code"]}")

    get login["url"]
    expect(page.at_css("h1").text).to eq("Sign in rbbot on frix?")
    expect(page.at_css("#cli-login-code").text).to eq(login["code"])
    post "/cli/logins/#{login["code"].downcase}/approve"
    expect(response).to redirect_to("/cli/logins/#{login["code"]}")
    expect(response).to have_http_status(:see_other)

    poll(login["secret"])
    token = json.fetch("token")
    get login["url"]
    expect(page.at_css("h1").text).to eq("rbbot is signed in on frix")
    expect(CliToken.authenticate(token)).to have_attributes(user: User.last, machine: "frix")
    expect(CliToken.sole.token_digest).not_to include(token)
    poll(login["secret"])
    expect(response).to have_http_status(:gone)
  end

  it "expires a login no one approves, and turns away a made-up secret" do
    login = start
    travel 11.minutes
    sign_in
    get login["url"]
    expect(page.at_css("h1").text).to eq("This sign-in has expired")
    poll(login["secret"])
    expect(response).to have_http_status(:gone)
    poll("made-up")
    expect(response).to have_http_status(:gone)
  end

  it "won't approve without a sign in" do
    login = start
    post "/cli/logins/#{login["code"]}/approve"
    expect(response).to redirect_to(sign_in_url)
    expect(CliLogin.sole).not_to be_approved
  end

  it "lists the machines signed in, each of which can be revoked" do
    sign_in
    CliToken.issue!(User.last, "frix")
    other = User.create!(sub: "user-2", role: "admin")
    CliToken.issue!(other, "dwarfstar")
    get "/"
    expect(page.at_css("#account-menu a[href='/cli/tokens']").text).to eq("CLI sign-ins")

    get "/cli/tokens"
    expect(page.css("li[id^=cli_token_] .font-medium").map(&:text)).to eq(["frix"])
    delete "/cli/tokens/#{CliToken.find_by(machine: "frix").id}"
    expect(CliToken.pluck(:machine)).to eq(["dwarfstar"])
    delete "/cli/tokens/#{CliToken.find_by(machine: "dwarfstar").id}"
    expect(response).to have_http_status(:not_found)
  end

  it "signs the CLI out everywhere when underbee no longer lets me in" do
    sign_in
    CliToken.issue!(User.last, "frix")
    Session.last.update!(checked_at: 2.hours.ago)
    stub_request(:get, "http://underbee.test/api/v1/session").to_return(status: 403, body: "{}")
    allow_any_instance_of(Tmux).to receive(:sessions).and_return([])
    get "/"
    expect(response).to redirect_to(sign_in_url)
    expect(CliToken.count).to eq(0)
  end
end
