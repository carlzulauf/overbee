require "rails_helper"

RSpec.describe "message inputs, saved as they're typed", type: :request do
  include ActiveJob::TestHelper

  def sign_in(uid = "user-1")
    auth = OmniAuth::AuthHash.new(
      provider: "underbee", uid:,
      credentials: {token: "access", refresh_token: "refresh", expires_in: 3600},
      extra: {raw_info: {"name" => "Carl", "email" => "carl@example.com", "role" => "admin"}}
    )
    OmniAuth.config.test_mode = true
    OmniAuth.config.mock_auth[:underbee] = auth
    Rails.application.env_config["omniauth.auth"] = auth
    get "/auth/underbee/callback"
  end

  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let!(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }
  let!(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(llm_model: model) }
  let(:base) { "/hosts/local/projects/app" }
  let(:chat_path) { "#{base}/chats/#{chat.id}" }

  before do
    tproj = [TprojProject.new("key" => "app", "abbr" => "ap", "session" => "ap", "dir" => "/src/app", "exists" => true)]
    allow_any_instance_of(Tmux).to receive(:sessions) { [] }
    allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
  end

  def type(path, content, version: 1, client: "laptop")
    put "#{path}/input", params: {content:, input_client: client, input_version: version}, as: :json
  end

  # What the page's input has in it. HTML drops a textarea's first newline.
  def shown(path)
    get path
    Nokogiri::HTML(response.body).at_css("form.composer textarea[name=content]").text.delete_prefix("\n")
  end

  it "needs a sign in" do
    type(chat_path, "Hi")
    expect(response).to redirect_to(sign_in_url)
    expect(ChatInput.count).to eq(0)
  end

  context "signed in" do
    before { sign_in }

    it "has each chat's, and the new chat's, on coming back, without touching the chat" do
      other = project.chats.create!(llm_model: model)
      expect { type(chat_path, "Half a\nthought ") }.not_to change { chat.reload.attributes }
      expect(response).to have_http_status(:no_content)
      type("#{base}/chats/new", "A new idea")

      expect(shown(chat_path)).to eq("Half a\nthought ")
      expect(shown("#{base}/chats/new")).to eq("A new idea")
      expect(shown("#{base}/chats/#{other.id}")).to eq("")
      expect(chat.messages.count + chat.queued_messages.count).to eq(0)
    end

    it "has each page save to its own" do
      [chat_path, "#{base}/chats/new"].each do |path|
        get path
        expect(Nokogiri::HTML(response.body).at_css("form.composer")["data-composer-save-url-value"]).to eq("#{path}/input")
      end
    end

    it "is each user's own" do
      type(chat_path, "Mine")
      sign_in("user-2")
      expect(shown(chat_path)).to eq("")
    end

    it "ignores a save older than the browser's last, but not another browser's" do
      type(chat_path, "Hello", version: 5)
      type(chat_path, "Hel", version: 3)
      expect(shown(chat_path)).to eq("Hello")
      type(chat_path, "From my phone", version: 2, client: "phone")
      expect(shown(chat_path)).to eq("From my phone")
    end

    it "is cleared once it's sent, and a late save doesn't bring it back" do
      type(chat_path, "Lint it", version: 1)
      post "#{chat_path}/messages", params: {content: "Lint it", input_client: "laptop", input_version: 3}
      type(chat_path, "Lint i", version: 2)
      expect(shown(chat_path)).to eq("")
    end

    it "keeps what's typed after sending, though it arrives first" do
      type(chat_path, "Lint it, and", version: 4)
      post "#{chat_path}/messages", params: {content: "Lint it", input_client: "laptop", input_version: 3}
      expect(shown(chat_path)).to eq("Lint it, and")
    end

    it "clears the new chat's once it starts a chat, or is saved as a draft" do
      [{}, {draft: "1"}].each_with_index do |params, i|
        type("#{base}/chats/new", "Lint it", version: i * 2)
        post "#{base}/chats", params: {content: "Lint it", input_client: "laptop", input_version: i * 2 + 1, **params}
        expect(response).to redirect_to("http://www.example.com#{base}/chats/#{Chat.last.id}")
        expect(shown("#{base}/chats/new")).to eq("")
      end
    end

    it "keeps a message that's refused" do
      post "#{base}/chats", params: {content: "/compact"}
      expect(shown("#{base}/chats/new")).to eq("/compact")

      draft = project.chats.create!(llm_model: model, draft: true)
      post "#{base}/chats/#{draft.id}/messages", params: {content: "/compact the start"}
      expect(shown("#{base}/chats/#{draft.id}")).to eq("/compact the start")
    end

    it "has a message the page is given beside what was typed, for the page to put together" do
      type("#{base}/chats/new", "A new idea")
      get "#{base}/chats/new", params: {message: "/review 5"}
      form = Nokogiri::HTML(response.body).at_css("form#new_chat")
      expect(form["data-composer-prefill-value"]).to eq("/review 5")
      expect(form.at_css("textarea[name=content]").text.strip).to eq("A new idea")
    end

    it "goes with its chat, and isn't found for one that's not there" do
      type(chat_path, "Hi")
      type("#{base}/chats/new", "Hi")
      chat.destroy!
      expect(ChatInput.sole.chat).to be_nil
      type(chat_path, "Hi")
      expect(response).to have_http_status(:not_found)
    end
  end
end
