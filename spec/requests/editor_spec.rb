require "rails_helper"

RSpec.describe "the editor", type: :request do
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

  let(:websocket) do
    {"Connection" => "Upgrade", "Upgrade" => "websocket", "Sec-WebSocket-Version" => "13", "Sec-WebSocket-Key" => "dGhlIHNhbXBsZSBub25jZQ=="}
  end

  before do
    stub_const("ENV", ENV.to_h.merge("OVERBEE_EDITOR" => "/nix/store/abcdefgh12-openvscode-server-1.0"))
  end

  it "needs a sign in, for the proxy too" do
    get "/editors/local/?folder=/etc"
    expect(response).to redirect_to("http://www.example.com/sign_in")
  end

  context "signed in" do
    before { sign_in }

    before do
      allow_any_instance_of(Tmux).to receive(:sessions).and_return([Tmux::SessionInfo.new("work", 1, 0, Time.current, Time.current, "/src/my app")])
      allow_any_instance_of(Host).to receive(:tproj_projects).and_return([])
    end

    it "opens on the project's directory, once the host's editor has started" do
      get "/hosts/local/projects/work/editor"

      page = Nokogiri::HTML(response.body)
      editor = page.at_css("[data-controller=editor]")
      expect(editor["data-editor-start-url-value"]).to eq("/hosts/local/editor")
      expect(editor["data-editor-src-value"]).to eq("/editors/local/?folder=%2Fsrc%2Fmy+app")
      expect(page.at_css("iframe[data-editor-target=frame]")["allow"]).to include("clipboard-write", "fullscreen")
      expect(editor["data-editor-projects-url-value"]).to eq("/")
      expect(editor["data-editor-terminal-url-value"]).to eq("/hosts/local/projects/work/terminal/new")
      expect(editor["data-editor-project-url-value"]).to eq("/hosts/local/projects/work/chats/new")
      expect(editor["data-editor-home-url-value"]).to eq("/hosts/local/projects/work")
      expect(page.css("[role=status] a").map { |link| [link["title"] || link.text, link["href"]] })
        .to eq([["‹ Projects", "/"], ["Project", "/hosts/local/projects/work"], ["rbbot", "/hosts/local/projects/work/chats/new"], ["Terminal", "/hosts/local/projects/work/terminal/new"], ["Editor", "/hosts/local/projects/work/editor"]])
      expect(page.at_css("[role=status] nav.join [aria-current=page]")["title"]).to eq("Editor")
      expect(page.at_css("header")).to be_nil
      expect(page.at_css("title").text).to eq("work · local · Editor | overbee")
      expect(page.css("link[rel=icon]").map { |icon| icon["href"] }).to contain_exactly(match(%r{\A/assets/tab-editor-\w+\.svg\z}))
    end

    it "opens an inactive tproj project's directory, and counts as an access" do
      allow_any_instance_of(Host).to receive(:tproj_projects)
        .and_return([TprojProject.new("key" => "app", "session" => "app", "dir" => "/src/app", "exists" => true)])
      get "/hosts/local/projects/app/editor"

      expect(Nokogiri::HTML(response.body).at_css("[data-controller=editor]")["data-editor-src-value"]).to eq("/editors/local/?folder=%2Fsrc%2Fapp")
      expect(hosts(:local).projects.find_by(key: "app").accessed_at).to be_within(1.second).of(Time.current)
    end

    it "sends a project that isn't there back to the list" do
      get "/hosts/local/projects/gone/editor"
      expect(response).to redirect_to(root_url)
    end

    it "isn't there without the editor package" do
      stub_const("ENV", ENV.to_h.except("OVERBEE_EDITOR"))
      get "/hosts/local/projects/work/editor"
      expect(response).to have_http_status(:not_found)
    end

    it "reports how starting is going" do
      allow_any_instance_of(Editor).to receive(:status).and_return({state: "failed", error: "nix isn't installed there"})
      post "/hosts/remote/editor"
      expect(response.parsed_body).to eq("state" => "failed", "error" => "nix isn't installed there")
    end

    it "stops the host's editor on exit" do
      expect_any_instance_of(Editor).to receive(:stop)
      delete "/hosts/remote/editor"
      expect(response).to have_http_status(:no_content)
    end

    describe "the proxy" do
      let(:upstream) { instance_double(UNIXSocket) }

      before { allow_any_instance_of(Editor).to receive(:connect).and_return(upstream) }

      it "passes the workbench's page on with the editor's settings and the theme as defaults, and overbee's script" do
        cookies[:overbee_theme] = "light"
        expect(EditorProxy).to receive(:start) do |_env, upstream:, path:, workbench:, script:|
          expect(path).to eq("/editors/local/?folder=%2Fsrc")
          expect(workbench["configurationDefaults"]).to include("workbench.colorTheme" => "Default Light Modern",
            "workbench.startupEditor" => "none", "editor.rulers" => [80, 100, 120], "rubyLsp.customRubyCommand" => 'eval "$(~/.local/bin/ruby_lsp_env)"')
          expect(workbench["productConfiguration"]).to eq("linkProtectionTrustedDomains" => ["https://overbee.invalid"])
          expect(script).to match(%r{\A/assets/editor_workbench-\h+\.js\z})
        end
        get "/editors/local/?folder=%2Fsrc"
      end

      it "leaves the theme to the system on auto" do
        expect(EditorProxy).to receive(:start).with(anything, hash_including(workbench: hash_including("configurationDefaults" => hash_including("window.autoDetectColorScheme" => true))))
        get "/editors/local/"
      end

      it "trusts every folder, without asking" do
        expect(EditorProxy).to receive(:start).with(anything, hash_including(workbench: hash_including("enableWorkspaceTrust" => false)))
        get "/editors/local/"
      end

      it "passes anything else on as it is" do
        expect(EditorProxy).to receive(:start).with(anything, upstream:, path: "/editors/local/static/out/main.js")
        get "/editors/local/static/out/main.js"
      end

      it "takes a WebSocket from overbee's own pages" do
        expect(EditorProxy).to receive(:start)
        get "/editors/local/oss-dev?reconnectionToken=x", headers: websocket.merge("Origin" => "http://www.example.com")
      end

      it "turns away a WebSocket from any other page" do
        expect(EditorProxy).not_to receive(:start)
        get "/editors/local/oss-dev?reconnectionToken=x", headers: websocket.merge("Origin" => "https://evil.example")
        expect(response).to have_http_status(:forbidden)
      end

      it "takes a write only from overbee's own pages" do
        post "/editors/local/anything", headers: {"Origin" => "https://evil.example"}
        expect(response).to have_http_status(:forbidden)
      end

      it "says when the editor can't be reached" do
        allow_any_instance_of(Editor).to receive(:connect).and_return(nil)
        allow_any_instance_of(Editor).to receive(:reconnect).and_return(nil)
        get "/editors/local/"
        expect(response).to have_http_status(:bad_gateway)
      end

      it "doesn't know a disabled host" do
        hosts(:remote).update!(enabled: false)
        get "/editors/remote/"
        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
