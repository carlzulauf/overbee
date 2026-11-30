require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "keyboard shortcuts", type: :request do
  let(:desktop_agent) { "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15 OverbeeDesktop/1" }

  def shortcuts(path = "/settings", headers: {})
    get path, headers: headers
    JSON.parse(Nokogiri::HTML(response.body).at_css("#overbee-shortcuts").text)
  end

  def rebind(**params)
    patch "/keybindings", params: params, as: :json
  end

  it "are on every page, a browser's or the desktop app's" do
    sign_in
    expect(shortcuts).to include("platform" => "web")
    expect(shortcuts["bindings"]).to include("fullscreen" => "Alt+Shift+F")
    expect(shortcuts["bindings"]).not_to have_key("close_tab")
    expect(shortcuts["reserved"]).to include("Ctrl+W")

    desktop = shortcuts(headers: {"User-Agent" => desktop_agent})
    expect(desktop).to include("platform" => "desktop", "reserved" => [])
    expect(desktop["bindings"]).to include("close_tab" => "Ctrl+W", "fullscreen" => "F11")
  end

  it "are kept for me when rebound, and reset" do
    sign_in
    rebind(platform: "desktop", action_id: "close_tab", combo: "Ctrl+Shift+W")
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["desktop"]).to include("close_tab" => "Ctrl+Shift+W")
    expect(User.last.keybindings).to eq("web" => {}, "desktop" => {"close_tab" => "Ctrl+Shift+W"})
    expect(shortcuts(headers: {"User-Agent" => desktop_agent})["bindings"]).to include("close_tab" => "Ctrl+Shift+W")

    rebind(platform: "web", action_id: "focus_search", combo: "")
    expect(shortcuts["bindings"]).to include("focus_search" => nil)

    rebind(platform: "desktop", action_id: "close_tab", reset: "1")
    expect(response.parsed_body["desktop"]).to include("close_tab" => "Ctrl+W")
    expect(User.last.keybindings["desktop"]).to eq({})
  end

  it "refuses what a browser keeps, and says why" do
    sign_in
    rebind(platform: "web", action_id: "settings", combo: "Ctrl+T")
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["error"]).to eq("Browsers keep Ctrl+T for themselves")
    expect(User.last.keybindings).to eq({})
  end

  it "has a row for each action on the settings page" do
    sign_in
    get "/settings"
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[aria-label='Close tab in the desktop app']").text).to eq("Ctrl+W")
    expect(page.at_css("[aria-label='Close tab in the browser']")).to be_nil
    expect(page.at_css("[aria-label='Toggle full screen in the browser']").text).to eq("Alt+Shift+F")
  end

  it "requires signing in to change" do
    rebind(platform: "web", action_id: "settings", combo: "Alt+K")
    expect(response).to redirect_to(sign_in_url)
  end

  it "has the desktop app's tab strip" do
    sign_in
    get "/desktop/tabs", headers: {"User-Agent" => desktop_agent}
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-controller=desktop-tabs]")).to be_present
    expect(page.css("template[data-icon]").map { it["data-icon"] }).to eq(%w[home rbbot terminal editor close])
  end
end
