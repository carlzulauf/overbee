require "rails_helper"

RSpec.describe "the theme", type: :request do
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

  def html_theme(path)
    get path
    Nokogiri::HTML(response.body).at_css("html")["data-theme"]
  end

  def pressed_theme
    Nokogiri::HTML(response.body).at_css("[aria-label=Theme] [aria-pressed=true]")["value"]
  end

  before { allow_any_instance_of(Tmux).to receive(:exists?).and_return(true) }

  it "follows the system until one is chosen" do
    sign_in
    expect(html_theme("/")).to be_nil
    expect(pressed_theme).to eq("auto")
  end

  it "keeps the chosen theme on every page, the terminal's included" do
    sign_in
    patch "/theme", params: { id: "dark" }
    expect(response).to have_http_status(:see_other)

    expect(html_theme("/")).to eq("abyss")
    expect(pressed_theme).to eq("dark")
    expect(html_theme("/hosts/local/sessions/work")).to eq("abyss")

    patch "/theme", params: { id: "light" }
    expect(html_theme("/")).to eq("emerald")
  end

  it "goes back to the system's for auto, or anything unknown" do
    sign_in
    patch "/theme", params: { id: "dark" }
    patch "/theme", params: { id: "auto" }
    expect(html_theme("/")).to be_nil

    patch "/theme", params: { id: "neon" }
    expect(html_theme("/")).to be_nil
  end

  it "requires signing in to change" do
    patch "/theme", params: { id: "dark" }
    expect(response).to redirect_to(sign_in_url)
  end
end
