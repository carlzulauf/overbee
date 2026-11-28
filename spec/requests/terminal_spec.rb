require "rails_helper"

RSpec.describe "the terminal page", type: :request do
  def sign_in
    auth = OmniAuth::AuthHash.new(
      provider: "underbee", uid: "user-1",
      credentials: {token: "access", refresh_token: "refresh", expires_in: 3600},
      extra: {raw_info: {"name" => "Carl", "email" => "carl@example.com", "role" => "admin"}}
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

  before do
    sign_in
    allow_any_instance_of(Tmux).to receive(:sessions).and_return([])
    allow_any_instance_of(Host).to receive(:tproj_projects).and_return([])
  end

  it "sends an ended session back to the list, saying so" do
    allow_any_instance_of(Tmux).to receive(:exists?).and_return(false)
    expect(alert_after("/hosts/local/sessions/work?ended=1")).to eq("This session has ended.")
  end

  it "sends a detached session back to the list, saying so" do
    get "/hosts/local/sessions/work/detached"
    expect(response).to redirect_to(root_url)
    follow_redirect!
    expect(Nokogiri::HTML(response.body).at_css("[role=status] span")&.text).to eq("Detached from work on local")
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

  describe "the menu's tools for the session's project" do
    def menu_links(path)
      get path
      Nokogiri::HTML(response.body).css("[data-terminal-target=menu] nav.join a").map { |link| [link["title"], link["href"]] }
    end

    before do
      stub_const("ENV", ENV.to_h.merge("OVERBEE_EDITOR" => "/nix/store/abcdefgh12-openvscode-server-1.0"))
      allow_any_instance_of(Tmux).to receive(:exists?) { |_tmux, name| name == "ob" }
      allow_any_instance_of(Tmux).to receive(:sessions).and_return([Tmux::SessionInfo.new("ob", 1, 0, Time.current, Time.current, "/src/overbee")])
      allow_any_instance_of(Host).to receive(:tproj_projects).and_return([
        TprojProject.new("key" => "overbee", "session" => "ob", "dir" => "/src/overbee", "exists" => true),
        TprojProject.new("key" => "app", "session" => "app-main", "dir" => "/src/app", "exists" => true)
      ])
    end

    it "has the project, host and tool in the tab, with the terminal's icon" do
      get "/hosts/local/sessions/ob"
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("title").text).to eq("overbee · local · Terminal | overbee")
      expect(page.css("link[rel=icon]").map { |icon| icon["href"] }).to contain_exactly(match(%r{\A/assets/tab-terminal-\w+\.svg\z}))
    end

    it "goes to the landing page, rbbot, terminal and editor of the project the session is" do
      expect(menu_links("/hosts/local/sessions/ob"))
        .to eq([["Project", "/hosts/local/projects/overbee"], ["rbbot", "/hosts/local/projects/overbee/chats/new"], ["Terminal", "/hosts/local/projects/overbee/terminal/new"], ["Editor", "/hosts/local/projects/overbee/editor"]])
    end

    it "or of the tproj project it's launching" do
      expect(menu_links("/hosts/local/sessions/app-main?launch=app"))
        .to eq([["Project", "/hosts/local/projects/app"], ["rbbot", "/hosts/local/projects/app/chats/new"], ["Terminal", "/hosts/local/projects/app/terminal/new"], ["Editor", "/hosts/local/projects/app/editor"]])
    end
  end

  it "knows where to go when its session ends" do
    allow_any_instance_of(Tmux).to receive(:exists?).and_return(true)
    get "/hosts/local/sessions/work"
    page = Nokogiri::HTML(response.body)
    terminal = page.at_css("[data-controller=terminal]")
    expect(terminal["data-terminal-ended-url-value"]).to eq("/hosts/local/sessions/work?ended=1")
    expect(terminal["data-terminal-detached-url-value"]).to eq("/hosts/local/sessions/work/detached")
  end
end
