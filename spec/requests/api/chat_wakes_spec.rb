require "rails_helper"

RSpec.describe "POST /api/chat_wakes, bin/deploy_from_chat's message", type: :request do
  include ActiveJob::TestHelper

  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3.6:35b", enabled: true) }
  let(:chat) { project.chats.create!(llm_model: model, title: "Ship it") }

  def json = JSON.parse(response.body)

  def wake(token, content = "The deploy succeeded")
    post "/api/chat_wakes", params: {token:, content:}, as: :json
  end

  it "starts the chat's next reply with it, signed in by the chat's token alone" do
    expect { wake(chat.generate_token_for(:wake)) }.to have_enqueued_job(ChatReplyJob).with(chat.id)
    expect(response).to have_http_status(:created)
    expect(chat.reload.status).to eq("generating")
    expect(chat.messages.last).to have_attributes(role: "user", content: "The deploy succeeded")
  end

  it "queues it while the model's replying" do
    chat.update!(status: "generating")
    expect { wake(chat.generate_token_for(:wake)) }.not_to have_enqueued_job(ChatReplyJob)
    expect(response).to have_http_status(:accepted)
    expect(chat.queued_messages.sole.content).to eq("The deploy succeeded")
  end

  it "turns away a token that isn't good, or has expired, and a chat that's archived" do
    wake("rbbot_not-a-wake-token")
    expect(response).to have_http_status(:unauthorized)
    expect(json["error"]).to eq("That wake token isn't good, or it's expired.")

    token = chat.generate_token_for(:wake)
    travel(11.minutes) { wake(token) }
    expect(response).to have_http_status(:unauthorized)

    chat.archive!
    wake(chat.generate_token_for(:wake))
    expect(response).to have_http_status(:conflict)
    expect(chat.messages).to be_empty
  end
end
