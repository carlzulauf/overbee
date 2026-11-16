require "rails_helper"

RSpec.describe "the terminal's theme colors", type: :request do
  def sign_in
    auth = OmniAuth::AuthHash.new(
      provider: "underbee", uid: "user-1",
      credentials: { token: "access", refresh_token: "refresh", expires_in: 3600 },
      extra: { raw_info: { "name" => "Carl", "email" => "carl@example.com", "role" => "admin" } },
    )
    OmniAuth.config.test_mode = true
    OmniAuth.config.mock_auth[:underbee] = auth
    Rails.application.env_config["omniauth.auth"] = auth
    get "/auth/underbee/callback"
  end

  def terminal
    get "/hosts/local/sessions/work"
    Nokogiri::HTML(response.body)
  end

  def theme_colors(page)
    page.at_css("[data-controller=terminal]")["data-terminal-theme-colors-value"]
  end

  def switch(page)
    page.at_css("form[action='/theme_colors'] input[type=checkbox]")
  end

  before do
    allow_any_instance_of(Tmux).to receive(:exists?).and_return(true)
    allow_any_instance_of(Tmux).to receive(:sessions).and_return([])
    allow_any_instance_of(Host).to receive(:tproj_projects).and_return([])
  end

  it "starts on, beside the menu's theme picker" do
    sign_in
    page = terminal
    expect(theme_colors(page)).to eq("true")
    expect(switch(page)["checked"]).to be_present
    expect(page.at_css("[aria-label=Theme] [aria-pressed=true]")["value"]).to eq("auto")
  end

  it "keeps the switch off until it's turned back on" do
    sign_in
    patch "/theme_colors", params: { id: "off" }
    expect(response).to have_http_status(:see_other)

    page = terminal
    expect(theme_colors(page)).to eq("false")
    expect(switch(page)["checked"]).to be_nil

    patch "/theme_colors", params: { id: "on" }
    expect(theme_colors(terminal)).to eq("true")
  end

  it "requires signing in to change" do
    patch "/theme_colors", params: { id: "off" }
    expect(response).to redirect_to(sign_in_url)
  end
end
