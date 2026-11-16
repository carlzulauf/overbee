require "rails_helper"

RSpec.describe "rbbot's chats", type: :request do
  include ActiveJob::TestHelper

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

  let(:tproj) { [TprojProject.new("key" => "app", "abbr" => "ap", "session" => "ap", "dir" => "/src/app", "exists" => true)] }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) } }
  let!(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }
  let!(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(llm_model: model) }
  let(:base) { "/hosts/local/projects/app" }

  before do
    allow_any_instance_of(Tmux).to receive(:sessions) { [] }
    allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
  end

  def page = Nokogiri::HTML(response.body)

  it "needs a sign in" do
    post "#{base}/chats", params: { content: "Hi" }
    expect(response).to redirect_to(sign_in_url)
    post "#{base}/chats/#{chat.id}/messages", params: { content: "Hi" }
    expect(response).to redirect_to(sign_in_url)
  end

  context "signed in" do
    before { sign_in }

    it "offers a new chat on the project's page, with the models to pick" do
      get base
      form = page.at_css("form#new_chat")
      expect(form["action"]).to eq("#{base}/chats")
      expect(form.css("select option").map(&:text)).to eq(["qwen3:30b"])
    end

    it "sends to the Models page when there's no model to pick" do
      model.update!(enabled: false)
      get base
      expect(page.at_css("form#new_chat")).to be_nil
      expect(page.at_css("a[href='/models']")).to be_present
    end

    it "starts a chat with its first message, which counts as an access" do
      expect { post "#{base}/chats", params: { content: "How many Ruby files?", llm_model_id: model.id, auto_run: "1" } }
        .to have_enqueued_job(ChatReplyJob)
      chat = Chat.last
      expect(response).to redirect_to("#{base}/chats/#{chat.id}")
      expect(chat).to have_attributes(project: project, llm_model: model, auto_run: true, title: "How many Ruby files?", status: "generating")
      expect(chat.messages.sole).to have_attributes(role: "user", content: "How many Ruby files?")
      expect(project.reload.accessed_at).to be_within(1.second).of(Time.current)
    end

    it "won't start an empty chat" do
      expect { post "#{base}/chats", params: { content: " " } }.not_to change(Chat, :count)
      expect(response).to redirect_to(base)
    end

    it "shows a chat, subscribed to its broadcasts, with its messages and the sidebar" do
      chat.messages.create!(role: "user", content: "Hi there")
      chat.messages.create!(role: "assistant", content: "Hello", output_tokens: 10, tokens_per_second: 20, context_tokens: 300, context_length: 32768)
      chat.update!(title: "Hi there")
      get "#{base}/chats/#{chat.id}"

      expect(response).to have_http_status(:ok)
      expect(page.at_css("turbo-cable-stream-source")["signed-stream-name"]).to be_present
      expect(page.css(".message").map { |message| message["data-role"] }).to eq(%w(user assistant))
      expect(page.at_css("#status_chat_#{chat.id}").text).to include("20 tok/s · 300 / 32k")
      expect(page.at_css("#chats .menu-active").text).to include("Hi there")
      expect(page.at_css("form[action='#{base}/chats/#{chat.id}/messages'] textarea")).to be_present
    end

    it "doesn't show another project's chat" do
      other = hosts(:local).projects.create!(key: "other", directory: "/src/other").chats.create!
      get "#{base}/chats/#{other.id}"
      expect(response).to have_http_status(:not_found)
    end

    it "sends my next message, which counts as an access" do
      project.update!(accessed_at: 1.day.ago)
      expect { post "#{base}/chats/#{chat.id}/messages", params: { content: "And then?" } }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      expect(response).to redirect_to("#{base}/chats/#{chat.id}")
      expect(chat.messages.last.content).to eq("And then?")
      expect(project.reload.accessed_at).to be_within(1.second).of(Time.current)
    end

    it "won't send while a reply is generating, or to an archived chat" do
      chat.update!(status: "generating")
      expect { post "#{base}/chats/#{chat.id}/messages", params: { content: "Hey" } }.not_to change(Message, :count)
      chat.update!(status: "idle", archived_at: Time.current)
      expect { post "#{base}/chats/#{chat.id}/messages", params: { content: "Hey" } }.not_to change(Message, :count)
    end

    describe "a tool call waiting on me" do
      let!(:call) do
        chat.update!(status: "waiting")
        chat.messages.create!(role: "assistant").tool_calls.create!(call_id: "c1", name: "execute_ruby",
          arguments: { code: "puts 1" }, status: "waiting", question: "Run this script?")
      end

      it "shows Run and Reject" do
        get "#{base}/chats/#{chat.id}"
        approval = page.at_css("#tool_call_#{call.id} .approval")
        expect(approval.css("form").map { |form| form["action"] })
          .to eq(["#{base}/chats/#{chat.id}/tool_calls/#{call.id}/approve", "#{base}/chats/#{chat.id}/tool_calls/#{call.id}/reject"])
        expect(page.at_css("#status_chat_#{chat.id} form")["action"]).to eq("#{base}/chats/#{chat.id}/stop")
      end

      it "runs it once approved" do
        expect { post "#{base}/chats/#{chat.id}/tool_calls/#{call.id}/approve" }.to have_enqueued_job(ChatReplyJob)
        expect(call.reload.decision).to eq("run")
      end

      it "rejects it, with my reason" do
        post "#{base}/chats/#{chat.id}/tool_calls/#{call.id}/reject", params: { reason: "Too risky" }
        expect(call.reload).to have_attributes(decision: "reject", reason: "Too risky")
      end

      it "stops waiting when stopped" do
        post "#{base}/chats/#{chat.id}/stop"
        expect(chat.reload.status).to eq("idle")
        expect(call.reload.status).to eq("stopped")
      end
    end

    it "changes the chat's model, to one that can be picked, and auto-run" do
      other = server.llm_models.create!(model_id: "gemma", enabled: true)
      patch "#{base}/chats/#{chat.id}", params: { chat: { llm_model_id: other.id, auto_run: "1" } }
      expect(chat.reload).to have_attributes(llm_model: other, llm_model_name: "gemma", auto_run: true)

      disabled = server.llm_models.create!(model_id: "off")
      patch "#{base}/chats/#{chat.id}", params: { chat: { llm_model_id: disabled.id } }
      expect(chat.reload.llm_model).to eq(other)
    end

    it "archives a chat, shown read-only, and unarchives it" do
      post "#{base}/chats/#{chat.id}/archive"
      expect(response).to redirect_to(base)
      expect(chat.reload).to be_archived

      get "#{base}/chats/#{chat.id}"
      expect(page.at_css("form[action$='/messages']")).to be_nil
      expect(page.at_css("form[action$='/unarchive']")).to be_present

      post "#{base}/chats/#{chat.id}/unarchive"
      expect(chat.reload).not_to be_archived
    end
  end
end
