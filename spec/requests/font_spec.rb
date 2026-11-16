require "rails_helper"

RSpec.describe "the terminal font", type: :request do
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

  def font_family(page)
    page.at_css("[data-controller=terminal]")["data-terminal-font-value"]
  end

  def pressed_font(page)
    page.at_css("[aria-label=Font] [aria-pressed=true]")["value"]
  end

  before do
    allow_any_instance_of(Tmux).to receive(:exists?).and_return(true)
    allow_any_instance_of(Tmux).to receive(:sessions).and_return([])
    allow_any_instance_of(Host).to receive(:tproj_projects).and_return([])
  end

  it "starts on FiraCode" do
    sign_in
    page = terminal
    expect(font_family(page)).to start_with('"Overbee FiraCode"')
    expect(pressed_font(page)).to eq("fira_code")
  end

  it "keeps the chosen font, for the emulator and its stylesheet both" do
    sign_in
    patch "/font", params: { id: "ubuntu_mono" }
    expect(response).to have_http_status(:see_other)

    page = terminal
    expect(font_family(page)).to start_with('"Overbee Ubuntu Mono"')
    expect(page.at_css("[data-controller=terminal]")["style"]).to include('--terminal-font: "Overbee Ubuntu Mono"')
    expect(pressed_font(page)).to eq("ubuntu_mono")
  end

  it "falls back to the first font for anything unknown" do
    sign_in
    patch "/font", params: { id: "comic_sans" }
    expect(pressed_font(terminal)).to eq("fira_code")
  end

  it "has a served face for every font" do
    css = Rails.root.join("app/assets/tailwind/application.css").read
    TerminalFont.all.each do |font|
      expect(css).to include(%(font-family: "#{font.family}"))
    end
    css.scan(/url\("([^"]+\.woff2)"\)/).flatten.each do |file|
      expect(Rails.root.join("app/assets/fonts", file)).to exist
    end
  end

  it "requires signing in to change" do
    patch "/font", params: { id: "ubuntu_mono" }
    expect(response).to redirect_to(sign_in_url)
  end
end
