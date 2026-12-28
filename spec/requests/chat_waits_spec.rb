require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "a chat's wait, on its page", type: :request do
  include ActiveJob::TestHelper

  let(:tproj) { [TprojProject.new("key" => "app", "abbr" => "ap", "session" => "ap", "dir" => "/src/app", "exists" => true)] }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(llm_model: model, title: "Ship it") }
  let(:base) { "/hosts/local/projects/app/chats/#{chat.id}" }
  let!(:wait) { ChatWait.start!(chat:, note: "Merge PR 13 if CI's green", minutes: 60, condition: %(!`gh pr checks 13`.include?("pending"))) }

  before do
    allow_any_instance_of(Tmux).to receive(:sessions) { [] }
    allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
  end

  def page = Nokogiri::HTML(response.body)

  it "needs a sign in" do
    post "#{base}/waits/#{wait.id}/wake"
    expect(response).to redirect_to(sign_in_url)
    expect(wait.reload.status).to eq("waiting")
  end

  context "signed in" do
    before { sign_in }

    it "shows the wait above the input: when, its check, the note, and buttons to wake the model or cancel it" do
      get base
      banner = page.at_css("#wait_chat_#{chat.id} .chat-wait")
      expect(banner.text.squish).to include("Waiting until #{wait.clock(wait.wake_at)}, or until its check is true", "checked every 60s", "Merge PR 13 if CI's green")
      expect(banner.at_css("pre").text).to eq(wait.condition)
      expect(banner.css("form").map { it["action"] }).to eq(["#{base}/waits/#{wait.id}/wake", "#{base}/waits/#{wait.id}"])
    end

    it "shows nothing once it's over" do
      wait.cancel!
      get base
      expect(page.at_css("#wait_chat_#{chat.id}").children.text.strip).to be_empty
    end

    it "wakes the model now, with its note" do
      expect { post "#{base}/waits/#{wait.id}/wake", as: :turbo_stream }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      expect(wait.reload).to have_attributes(status: "woke", woke_because: "now")
      expect(chat.messages.last.content).to include("I woke you early", "after 0 checks of its condition", "Merge PR 13 if CI's green")
    end

    it "cancels it without waking the model" do
      expect { delete "#{base}/waits/#{wait.id}", as: :turbo_stream }.not_to have_enqueued_job(ChatReplyJob)
      expect(wait.reload.status).to eq("cancelled")
      expect(chat.messages).to be_empty
    end

    it "won't touch another chat's wait" do
      other = project.chats.create!(llm_model: model)
      post "/hosts/local/projects/app/chats/#{other.id}/waits/#{wait.id}/wake"
      expect(response).to have_http_status(:not_found)
      expect(wait.reload.status).to eq("waiting")
    end
  end
end
