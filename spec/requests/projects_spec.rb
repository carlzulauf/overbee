require "rails_helper"

RSpec.describe "a project", type: :request do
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

  let(:sessions) { [Tmux::SessionInfo.new("ob", 2, 0, Time.current, Time.current, "/src/overbee")] }
  let(:tproj) do
    [
      TprojProject.new("key" => "overbee", "abbr" => "ob", "session" => "ob", "dir" => "/src/overbee", "exists" => true),
      TprojProject.new("key" => "app", "abbr" => "ap", "session" => "ap", "dir" => "/src/app", "exists" => true),
      TprojProject.new("key" => "box", "session" => "box", "dir" => "/src/box", "exists" => true, "distrobox" => "fedora")
    ]
  end

  before do
    allow_any_instance_of(Tmux).to receive(:sessions) { sessions }
    allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
  end

  def accessed_at(key)
    hosts(:local).projects.find_by(key: key)&.accessed_at
  end

  it "needs a sign in" do
    get "/hosts/local/projects/overbee"
    expect(response).to redirect_to(sign_in_url)
  end

  context "signed in" do
    before { sign_in }

    describe "its new chat page" do
      it "has rbbot's navbar, the project's name and host, and its tools" do
        stub_const("ENV", ENV.to_h.merge("OVERBEE_EDITOR" => "/nix/store/abcdefgh12-openvscode-server-1.0"))
        get "/hosts/local/projects/overbee/chats/new"

        page = Nokogiri::HTML(response.body)
        expect(page.at_css("title").text).to eq("ob · local · rbbot | overbee")
        expect(JSON.parse(page.at_css("script#overbee-page").text)).to include("key" => "overbee", "name" => "ob", "local" => true, "tool" => "rbbot")
        expect(page.css("link[rel=icon]").map { |icon| icon["href"] }).to contain_exactly(match(%r{\A/assets/rbbot-\w+\.svg\z}))
        navbar = page.at_css(".navbar")
        expect(navbar.at_css("a.btn").text).to eq("Overbee")
        expect(navbar.at_css("a.btn")["href"]).to eq("/")
        expect(navbar.at_css("a[aria-label=rbbot] svg title").text).to eq("Robot frog")
        expect(navbar.at_css("a[aria-label=rbbot]")["href"]).to eq("/hosts/local/projects/overbee/chats/new")
        expect(page.at_css("section header h1").text.squish).to eq("overbee@local")
        expect(page.css("section header nav.join a").map { |link| [link["title"], link["href"]] })
          .to eq([["Project", "/hosts/local/projects/overbee"], ["rbbot", "/hosts/local/projects/overbee/chats/new"], ["Terminal", "/hosts/local/projects/overbee/terminal/new"], ["Editor", "/hosts/local/projects/overbee/editor"]])
        expect(page.at_css("#project-chat")).to be_present
      end

      it "has Overbee's name reload rbbot's page in the desktop app, which has its own way home" do
        get "/hosts/local/projects/overbee/chats/new",
          headers: {"User-Agent" => "Mozilla/5.0 AppleWebKit/605.1.15 (KHTML, like Gecko) OverbeeDesktop/1"}

        navbar = Nokogiri::HTML(response.body).at_css(".navbar")
        expect(navbar.at_css("a.btn").text).to eq("Overbee")
        expect(navbar.at_css("a.btn")["href"]).to eq("/hosts/local/projects/overbee/chats/new")
        expect(navbar.at_css("a[aria-label=rbbot]")["href"]).to eq("/hosts/local/projects/overbee/chats/new")
      end

      it "counts as an access, saving the project the first time" do
        get "/hosts/local/projects/app"
        expect(response).to have_http_status(:ok)
        expect(accessed_at("app")).to be_within(1.second).of(Time.current)
      end

      it "opens a session's project, named after it, with any name tmux allows" do
        sessions << Tmux::SessionInfo.new("my notes", 1, 0, Time.current, Time.current, "/notes")
        get "/hosts/local/projects/my%20notes"

        expect(response).to have_http_status(:ok)
        expect(hosts(:local).projects.find_by(key: "my notes").directory).to eq("/notes")
      end

      it "sends a project that isn't there back to the dashboard" do
        get "/hosts/local/projects/nope"
        expect(response).to redirect_to(root_url)
      end

      it "isn't there on a host that's unknown" do
        get "/hosts/nope/projects/overbee"
        expect(response).to have_http_status(:not_found)
      end
    end

    it "sends the old rbbot and terminal addresses to the new ones" do
      get "/hosts/local/projects/my%20notes/rbbot"
      expect(response).to redirect_to("http://www.example.com/hosts/local/projects/my%20notes/chats/new")
      get "/hosts/local/projects/overbee/terminal"
      expect(response).to redirect_to("http://www.example.com/hosts/local/projects/overbee/terminal/new")
    end

    describe "its new terminal" do
      it "opens an active project's session" do
        get "/hosts/local/projects/overbee/terminal/new"
        expect(response).to redirect_to("http://www.example.com/hosts/local/sessions/ob")
        expect(accessed_at("overbee")).to be_present
      end

      it "launches an inactive tproj project in the terminal" do
        get "/hosts/local/projects/app/terminal/new"
        expect(response).to redirect_to("http://www.example.com/hosts/local/sessions/ap?launch=ap")
        expect(accessed_at("app")).to be_present
      end

      it "starts a session again for a project that was a session" do
        hosts(:local).projects.create!(key: "notes", directory: "/notes")
        expect_any_instance_of(Tmux).to receive(:create).with("notes", directory: "/notes").and_return(true)

        get "/hosts/local/projects/notes/terminal/new"
        expect(response).to redirect_to("http://www.example.com/hosts/local/sessions/notes")
      end

      it "doesn't start a session for a link on another site" do
        hosts(:local).projects.create!(key: "notes", directory: "/notes")
        expect_any_instance_of(Tmux).not_to receive(:create)

        get "/hosts/local/projects/notes/terminal/new", headers: {"Sec-Fetch-Site" => "same-site"}
        expect(response).to redirect_to("http://www.example.com/hosts/local/projects/notes")
      end

      it "says when a project can't be launched" do
        get "/hosts/local/projects/box/terminal/new"
        expect(response).to redirect_to(root_url)
        expect(flash[:alert]).to eq("box can't be started on local")
        expect(accessed_at("box")).to be_nil
      end
    end
  end
end
