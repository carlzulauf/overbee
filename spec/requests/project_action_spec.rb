require "rails_helper"

RSpec.describe "what clicking a project opens", type: :request do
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

  def picker
    get "/settings"
    Nokogiri::HTML(response.body).at_css("[aria-label='Projects open in']")
  end

  def pressed
    get "/settings"
    Nokogiri::HTML(response.body).at_css("[aria-label='Projects open in'] [aria-pressed=true]")["value"]
  end

  def project_link
    get "/hosts/local", headers: {"Turbo-Frame" => "host_local"}
    Nokogiri::HTML(response.body).at_css("li.list-row > a")["href"]
  end

  before do
    session = Tmux::SessionInfo.new("work", 1, 0, Time.current, Time.current, "/tmp")
    allow_any_instance_of(Tmux).to receive(:sessions).and_return([session])
    allow_any_instance_of(Tmux).to receive(:windows).and_return([])
    allow_any_instance_of(Host).to receive(:tproj_projects).and_return([])
    allow(Editor).to receive(:available?).and_return(true)
  end

  it "is the project's landing page until another's chosen" do
    sign_in
    expect(pressed).to eq("home")
    expect(project_link).to eq("/hosts/local/projects/work")
  end

  it "is picked on the settings page, with the tools pill, not in the account menu" do
    sign_in
    expect(picker.css("button").map { |button| [button["title"], button["value"]] }).to eq([%w[Project home], %w[rbbot rbbot], %w[Terminal terminal], %w[Editor editor]])
    expect(picker.ancestors("form").first["action"]).to eq("/project_action")
    expect(picker["class"]).to include("join")

    allow(Editor).to receive(:available?).and_return(false)
    expect(picker.css("button").map { |button| button["title"] }).to eq(%w[Project rbbot Terminal])

    get "/"
    expect(Nokogiri::HTML(response.body).at_css("[aria-label='Projects open in']")).to be_nil
  end

  it "keeps the chosen action on this device" do
    sign_in
    patch "/project_action", params: {id: "terminal"}
    expect(response).to have_http_status(:see_other)
    expect(pressed).to eq("terminal")
    expect(project_link).to eq("/hosts/local/projects/work/terminal/new")

    patch "/project_action", params: {id: "editor"}
    expect(project_link).to eq("/hosts/local/projects/work/editor")

    patch "/project_action", params: {id: "rbbot"}
    expect(project_link).to eq("/hosts/local/projects/work/chats/new")

    patch "/project_action", params: {id: "home"}
    expect(cookies[:overbee_project_action]).to be_blank
    expect(project_link).to eq("/hosts/local/projects/work")
  end

  it "goes back to the landing page for anything unknown" do
    sign_in
    patch "/project_action", params: {id: "terminal"}
    patch "/project_action", params: {id: "kill"}
    expect(pressed).to eq("home")
  end

  it "requires signing in to change" do
    patch "/project_action", params: {id: "terminal"}
    expect(response).to redirect_to(sign_in_url)
  end
end
