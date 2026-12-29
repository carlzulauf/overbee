require "rails_helper"

RSpec.describe "signing in", type: :request do
  def mock_auth(role:, sub: "user-1")
    OmniAuth::AuthHash.new(
      provider: "underbee", uid: sub,
      credentials: {token: "access", refresh_token: "refresh", expires_in: 3600},
      extra: {raw_info: {"name" => "Carl", "email" => "carl@example.com", "role" => role}}
    )
  end

  def sign_in(role: "admin")
    OmniAuth.config.test_mode = true
    OmniAuth.config.mock_auth[:underbee] = mock_auth(role: role)
    Rails.application.env_config["omniauth.auth"] = mock_auth(role: role)
    get "/auth/underbee/callback"
  end

  def stub_session(status:, role: "admin")
    stub_request(:get, "http://underbee.test/api/v1/session")
      .to_return(status: status, body: {user: {name: "Carl", email: "c@e", role: role}}.to_json)
  end

  before { allow_any_instance_of(Tmux).to receive(:sessions).and_return([]) }
  before { allow_any_instance_of(Tmux).to receive(:windows).and_return([]) }
  before { allow_any_instance_of(Host).to receive(:tproj_projects).and_return([]) }

  it "sends visitors to sign in" do
    get "/"
    expect(response).to redirect_to(sign_in_url)
  end

  it "goes back to the page asked for, signed out" do
    get "/settings"
    sign_in
    expect(response).to redirect_to("/settings")
  end

  context "in the desktop app's strip" do
    it "sends it to its own signed-out page, not back to it after signing in" do
      get "/settings"
      get "/desktop/tabs"
      expect(response).to redirect_to(desktop_signed_out_url)
      sign_in
      expect(response).to redirect_to("/settings")
    end

    it "is the title bar alone signed out, with its ×, and doesn't ask for tabs" do
      get "/desktop/signed_out"
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Sign in to Overbee", 'data-action="desktop-tabs#quit"', 'data-desktop-tabs-signed-out-value="true"')
    end

    it "goes back to the tabs once signed in" do
      sign_in
      get "/desktop/signed_out"
      expect(response).to redirect_to(desktop_tabs_url)
    end

    it "scrolls its tabs, by the arrows either side, when they don't fit" do
      sign_in
      get "/desktop/tabs"
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('data-desktop-tabs-target="scroller"',
        'data-action="desktop-tabs#scrollTabsLeft"', 'data-action="desktop-tabs#scrollTabsRight"')
    end
  end

  it "lets global admins in" do
    sign_in
    expect(response).to redirect_to(root_url)
    get "/"
    expect(response).to have_http_status(:ok)
    expect(Session.last.access_token).to eq("access")
  end

  it "doesn't give anyone else a session" do
    sign_in(role: "member")
    expect(response).to redirect_to(sign_in_url)
    expect(Session.count).to eq(0)
    get "/"
    expect(response).to redirect_to(sign_in_url)
  end

  context "when the hourly recheck is due" do
    before do
      sign_in
      Session.last.update!(checked_at: 2.hours.ago)
    end

    it "carries on when underbee is down" do
      stub_request(:get, "http://underbee.test/api/v1/session").to_timeout
      get "/"
      expect(response).to have_http_status(:ok)
      expect(Session.count).to eq(1)
    end

    it "carries on when underbee is erroring" do
      stub_session(status: 500)
      get "/"
      expect(response).to have_http_status(:ok)
    end

    it "ends the session when underbee refuses" do
      stub_session(status: 403)
      get "/"
      expect(response).to redirect_to(sign_in_url)
      expect(Session.count).to eq(0)
    end

    it "ends the session of someone no longer a global admin" do
      stub_session(status: 200, role: "member")
      get "/"
      expect(response).to redirect_to(sign_in_url)
      expect(Session.count).to eq(0)
    end

    it "marks the session checked when all's well" do
      stub_session(status: 200)
      get "/"
      expect(Session.last.checked_at).to be > 1.minute.ago
    end
  end

  describe "the terminal socket" do
    let(:upgrade) { {"HTTP_CONNECTION" => "Upgrade", "HTTP_UPGRADE" => "websocket", "HTTP_HOST" => "overbee.test"} }

    before { sign_in }

    it "refuses a page on another origin" do
      get "/hosts/local/sessions/main/socket", headers: upgrade.merge("HTTP_ORIGIN" => "https://evil.mrks.io")
      expect(response).to have_http_status(:forbidden)
    end

    it "refuses a request with no origin" do
      get "/hosts/local/sessions/main/socket", headers: upgrade
      expect(response).to have_http_status(:forbidden)
    end

    it "refuses non-WebSocket requests" do
      get "/hosts/local/sessions/main/socket"
      expect(response).to have_http_status(:upgrade_required)
    end

    it "404s for unknown hosts" do
      get "/hosts/nope/sessions/main/socket", headers: upgrade.merge("HTTP_ORIGIN" => "http://overbee.test")
      expect(response).to have_http_status(:not_found)
    end
  end
end
