require "rails_helper"

RSpec.describe "managing machines", type: :request do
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

  def page
    Nokogiri::HTML(response.body)
  end

  before { sign_in }

  it "adds a machine, reached over SSH, at the end of the list" do
    post "/hosts", params: {host: {name: "frix", ssh: " carl@frix "}}

    expect(response).to redirect_to(root_url)
    expect(Host.ordered.last).to have_attributes(name: "frix", ssh: "carl@frix", enabled: true)
    get "/"
    expect(page.css("turbo-frame[src]").map { |frame| frame["src"] }).to eq(%w[/hosts/local /hosts/remote /hosts/frix])
  end

  it "adds the machine overbee runs on when there's no SSH target" do
    post "/hosts", params: {host: {name: "here", ssh: ""}}
    expect(Host.find_by(name: "here")).to be_local
  end

  it "refuses a taken name, or an SSH target ssh would read as an option" do
    post "/hosts", params: {host: {name: "Local"}}
    follow_redirect!
    expect(response.body).to include("Name has already been taken")

    expect { post "/hosts", params: {host: {name: "evil", ssh: "-oProxyCommand=touch"}} }.not_to change(Host, :count)
    expect { post "/hosts", params: {host: {name: "../x"}} }.not_to change(Host, :count)
  end

  it "disables a machine, which is then listed without being asked for anything" do
    expect_any_instance_of(Tmux).not_to receive(:sessions)
    patch "/hosts/remote", params: {enabled: false}

    expect(response).to redirect_to(root_url)
    expect(hosts(:remote).reload).not_to be_enabled
    get "/"
    expect(page.css("turbo-frame[src]").map { |frame| frame["src"] }).to eq(%w[/hosts/local])
    disabled = page.at_css("details.collapse:has(summary:contains('Disabled machines (1)'))")
    expect(disabled.at_css("li.list-row").text).to include("remote", "carl@remote")
    expect(disabled.css("li.list-row button").map(&:text)).to eq(%w[Enable Delete])
    expect(page.css("select[name=host_name]")).to be_empty

    get "/hosts/remote"
    expect(response).to have_http_status(:not_found)
    get "/hosts/remote/sessions/work"
    expect(response).to have_http_status(:not_found)
  end

  it "enables a disabled machine" do
    hosts(:remote).update!(enabled: false)
    patch "/hosts/remote", params: {enabled: true}
    expect(hosts(:remote).reload).to be_enabled
  end

  it "moves a machine up or down the dashboard, and keeps it there" do
    patch "/hosts/remote/move", params: {direction: "up"}

    expect(response).to redirect_to(root_url)
    get "/"
    expect(page.css("turbo-frame[src]").map { |frame| frame["src"] }).to eq(%w[/hosts/remote /hosts/local])
    expect(page.css("form[action='/hosts/remote/move'] button[disabled]").map(&:text)).to eq(["Move up"])
    expect(page.css("form[action='/hosts/local/move'] button[disabled]").map(&:text)).to eq(["Move down"])

    patch "/hosts/remote/move", params: {direction: "up"}
    expect(Host.ordered.pluck(:name)).to eq(%w[remote local])
    patch "/hosts/remote/move", params: {direction: "down"}
    expect(Host.ordered.pluck(:name)).to eq(%w[local remote])
  end

  it "deletes a machine" do
    delete "/hosts/remote"
    expect(response).to redirect_to(root_url)
    expect(Host.pluck(:name)).to eq(%w[local])
  end

  it "says when no machine is enabled, offering only to add one" do
    Host.update_all(enabled: false)
    get "/"
    expect(response.body).to include("No machines are enabled")
    expect(page.css("form[action='/sessions'], [data-refresh-all-target]")).to be_empty
    expect(page.at_css("[popover] form[action='/hosts']")).to be_present
  end

  it "is not found for an unknown machine" do
    delete "/hosts/nope"
    expect(response).to have_http_status(:not_found)
  end
end
