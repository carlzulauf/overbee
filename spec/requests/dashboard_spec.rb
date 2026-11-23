require "rails_helper"

RSpec.describe "the dashboard", type: :request do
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

  before { allow_any_instance_of(Tmux).to receive(:windows).and_return([]) }
  before { allow_any_instance_of(Host).to receive(:tproj_projects).and_return([]) }

  describe "GET /" do
    it "renders a skeleton frame per host without asking any of them for status" do
      expect_any_instance_of(Tmux).not_to receive(:sessions)
      sign_in
      get "/"

      page = Nokogiri::HTML(response.body)
      expect(page.css("turbo-frame").map { |frame| frame["src"] }).to eq(%w(/hosts/local /hosts/remote))
      expect(page.css("turbo-frame [aria-busy]").size).to eq(2)
    end

    it "leaves auto-refresh off, at 20 seconds, within 5 to 300" do
      allow_any_instance_of(Tmux).to receive(:sessions).and_return([])
      sign_in
      get "/"

      page = Nokogiri::HTML(response.body)
      expect(page.css("[data-controller~=poll]").size).to eq(2)
      expect(page.css("[data-poll-target=toggle], [data-refresh-all-target=toggle]").size).to eq(3)
      expect(page.css("input[type=checkbox][checked]")).to be_empty
      seconds = page.css("input[type=range], input[type=number]")
      expect(seconds.size).to eq(6)
      expect(seconds.map { |input| %w(value min max).map { |attribute| input[attribute] } }.uniq).to eq([%w(20 5 300)])
    end

    it "packs each machine, then the disabled ones, whole into the full width's columns" do
      expect_any_instance_of(Tmux).not_to receive(:sessions)
      hosts(:remote).update!(enabled: false)
      sign_in
      get "/"

      page = Nokogiri::HTML(response.body)
      main = page.at_css("main")["class"].split
      expect(main).to include("w-full")
      expect(main).not_to include("max-w-3xl")
      items = page.css(".machine-columns > *")
      expect(items.size).to eq(2)
      expect(items.first.at_css("turbo-frame")["src"]).to eq("/hosts/local")
      expect(items.last.name).to eq("details")
      expect(items.last.text).to include("Disabled machines (1)")
    end
  end

  describe "GET /hosts/:host_name" do
    it "renders that host's frame, with no src of its own for Turbo to reject" do
      allow_any_instance_of(Tmux).to receive(:sessions).and_return([])
      sign_in
      get "/hosts/local", headers: { "Turbo-Frame" => "host_local" }

      frame = Nokogiri::HTML(response.body).at_css("turbo-frame#host_local")
      expect(frame["src"]).to be_nil
      expect(frame.text).to include("local", "No projects")
    end

    it "shows an unreachable host as offline" do
      allow_any_instance_of(Tmux).to receive(:sessions).and_return(nil)
      sign_in
      get "/hosts/remote"
      expect(response.body).to include("offline")
    end

    it "is not found for an unknown host" do
      allow_any_instance_of(Tmux).to receive(:sessions).and_return([])
      sign_in
      get "/hosts/nope"
      expect(response).to have_http_status(:not_found)
    end

    it "requires signing in" do
      get "/hosts/local"
      expect(response).to redirect_to(sign_in_url)
    end
  end
end
