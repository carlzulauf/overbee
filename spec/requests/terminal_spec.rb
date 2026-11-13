require "rails_helper"

RSpec.describe "the terminal page", type: :request do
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

  def alert_after(path)
    get path
    expect(response).to redirect_to(root_url)
    follow_redirect!
    Nokogiri::HTML(response.body).at_css("[role=alert] span")&.text
  end

  before { sign_in }

  it "sends an ended session back to the list, saying so" do
    allow_any_instance_of(Tmux).to receive(:exists?).and_return(false)
    expect(alert_after("/hosts/local/sessions/work?ended=1")).to eq("This session has ended.")
  end

  it "says a session that was never there isn't running" do
    allow_any_instance_of(Tmux).to receive(:exists?).and_return(false)
    expect(alert_after("/hosts/local/sessions/work")).to eq("work isn't running on local")
  end

  it "still opens a session that's running again" do
    allow_any_instance_of(Tmux).to receive(:exists?).and_return(true)
    get "/hosts/local/sessions/work?ended=1"
    expect(response).to have_http_status(:ok)
  end

  it "knows where to go when its session ends" do
    allow_any_instance_of(Tmux).to receive(:exists?).and_return(true)
    get "/hosts/local/sessions/work"
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-controller=terminal]")["data-terminal-ended-url-value"]).to eq("/hosts/local/sessions/work?ended=1")
  end
end
