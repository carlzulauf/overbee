require "rails_helper"

RSpec.describe "Ruby processes", type: :request do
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

  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) } }
  let!(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }
  let!(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(llm_model: model, title: "Counting") }
  let(:base) { "/hosts/local/projects/app" }

  before do
    sign_in
    allow_any_instance_of(Tmux).to receive(:sessions) { [] }
    allow_any_instance_of(Host).to receive(:tproj_projects) { [] }
  end

  def page = Nokogiri::HTML(response.body)

  it "shows a chat's REPL page, a terminal on its socket" do
    get "#{base}/ruby/chat-#{chat.id}"
    expect(response).to have_http_status(:ok)
    terminal = page.at_css("[data-controller=terminal]")
    expect(terminal["data-terminal-socket-url-value"]).to eq("#{base}/ruby/chat-#{chat.id}/socket")
    expect(terminal["data-terminal-detached-url-value"]).to eq("#{base}/chats/#{chat.id}")
    expect(page.text).to include("Ruby: Counting")
  end

  it "opens the project's own REPL" do
    post "#{base}/ruby"
    expect(response).to redirect_to("#{base}/ruby/project-#{project.id}")
    get response.location
    expect(page.text).to include("Ruby: app")
  end

  it "has no page for another project's process, or a chat that isn't there" do
    other = hosts(:local).projects.create!(key: "other", directory: "/src/other")
    get "#{base}/ruby/project-#{other.id}"
    expect(response).to have_http_status(:not_found)
    get "#{base}/ruby/chat-424242"
    expect(response).to have_http_status(:not_found)
  end

  it "ends a process, marking its record stopped" do
    process = RubyProcess.create!(host: hosts(:local), project:, chat:, name: "chat-#{chat.id}", started_at: Time.current, pid: 1)
    expect(Rbbot::Resident).to receive(:shutdown).with(hosts(:local), "chat-#{chat.id}").and_return(true)
    delete "#{base}/ruby/chat-#{chat.id}"
    expect(response).to have_http_status(:see_other)
    expect(process.reload.status).to eq("stopped")
  end

  it "answers the socket only as a WebSocket" do
    get "#{base}/ruby/chat-#{chat.id}/socket"
    expect(response).to have_http_status(:upgrade_required)
  end

  it "lists the running processes in the project's sidebar and on its dashboard, not the home page" do
    RubyProcess.create!(host: hosts(:local), project:, chat:, name: "chat-#{chat.id}", started_at: 5.minutes.ago, pid: 1,
      memory: 50.megabytes, scripts_count: 3)
    RubyProcess.create!(host: hosts(:local), project:, name: "project-#{project.id}", started_at: 1.hour.ago, pid: 2, status: "gone")

    get "#{base}/chats"
    rows = page.css("#ruby_processes_project_#{project.id} li")
    expect(rows.map { it.text.squish }).to eq(["Counting 5 minutes · 50 MB · 3 scripts"])
    expect(rows.first.at_css("a[href='#{base}/ruby/chat-#{chat.id}']")).to be_present
    expect(rows.first.at_css("form[action='#{base}/ruby/chat-#{chat.id}']")).to be_present

    get base
    expect(page.css("#ruby_processes_card_project_#{project.id} li").map { it.text.squish }).to eq(["Counting 5 minutes · 50 MB · 3 scripts"])

    get "/"
    expect(page.text).not_to include("Ruby processes")
  end
end
