require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "sending, exporting and importing chats", type: :request do
  include ActiveJob::TestHelper

  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let!(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }
  let!(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(llm_model: model, title: "Count the files", slug: "count") }
  let(:base) { "/hosts/local/projects/app" }
  let(:token) { "a" * 64 }

  before do
    allow_any_instance_of(Tmux).to receive(:sessions) { [] }
    allow_any_instance_of(Host).to receive(:tproj_projects) { [] }
    allow(ChatTransfer).to receive(:token) { token }
    allow(Socket).to receive(:gethostname) { "local" }
    chat.messages.create!(role: "user", content: "How many files?")
  end

  def export_payload = JSON.parse(ChatTransfer.export(chat).to_json)

  it "takes in a chat from another overbee that has the machine's transfer token, or a CLI token, and nothing else" do
    payload = {transfer: export_payload}

    post "/api/chat_imports", params: payload, as: :json
    expect(response).to have_http_status(:unauthorized)
    post "/api/chat_imports", params: payload, as: :json, headers: bearer("b" * 64)
    expect(response).to have_http_status(:unauthorized)

    expect { post "/api/chat_imports", params: payload, as: :json, headers: bearer(token) }.to change(Chat, :count).by(1)
    expect(response).to have_http_status(:created)
    received = JSON.parse(response.body)["chat"]
    expect(received).to include("slug" => "count-2", "machine" => "local", "project" => "app", "environment" => "test")
    expect(received["url"]).to eq("http://overbee.test/hosts/local/projects/app/chats/#{received["id"]}")
    expect(Chat.find(received["id"]).messages.map(&:content)).to eq(["How many files?"])

    post "/api/chat_imports", params: payload, as: :json, headers: bearer(cli_token)
    expect(response).to have_http_status(:created)

    post "/api/chat_imports", params: {transfer: {version: 99}}, as: :json, headers: bearer(token)
    expect(response).to have_http_status(:unprocessable_content)
    expect(JSON.parse(response.body)["error"]).to include("version 1")
  end

  it "exports a chat to a file, which the new chat page imports" do
    sign_in
    get "#{base}/chats/#{chat.id}"
    expect(response.body).to include("Export to file", "Send to machine")

    get "#{base}/chats/#{chat.id}/export"
    expect(response.headers["Content-Disposition"]).to include("count.overbee-chat.json")
    file = Rack::Test::UploadedFile.new(StringIO.new(response.body), "application/json", original_filename: "count.overbee-chat.json")

    get "#{base}/chats/new"
    expect(response.body).to include("Import chat")
    expect { post "#{base}/chats/import", params: {file:} }.to change(Chat, :count).by(1)
    imported = Chat.order(:id).last
    expect(response).to redirect_to("http://www.example.com#{base}/chats/#{imported.id}")
    expect(imported).to have_attributes(project:, title: "Count the files", slug: "count-2")
  end

  it "turns away a file that isn't an exported chat" do
    sign_in
    file = Rack::Test::UploadedFile.new(StringIO.new("not json"), "application/json", original_filename: "x.json")
    expect { post "#{base}/chats/import", params: {file:} }.not_to change(Chat, :count)
    expect(flash[:alert]).to eq("That file isn't an exported chat")
  end

  it "lists the overbees to send to, and sends in a job" do
    sign_in
    destination = ChatDestination.new(host: hosts(:remote), port: 3336, environment: "production", checkout: nil)
    allow(ChatDestination).to receive(:scan) { [destination] }
    get "#{base}/chats/#{chat.id}/sends"
    expect(response.body).to include("chat-send-remote-3336", "production", "running on 3336")

    expect {
      post "#{base}/chats/#{chat.id}/sends", params: {machine: "remote", port: "3336", label: "remote (production)"}, as: :turbo_stream
    }.to have_enqueued_job(ChatSendJob).with(chat.id, "remote", 3336)
    expect(response.body).to include("Sending", "remote (production)")

    allow(ChatDestination).to receive(:find).with(hosts(:remote), 3336) { destination }
    allow(destination).to receive(:send!).with(chat) { {"id" => 3, "slug" => "count", "url" => "https://overbee.mrks.io/x"} }
    allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
    perform_enqueued_jobs
    expect(Turbo::StreamsChannel).to have_received(:broadcast_replace_to).with([chat, :sends], target: "chat-send-remote-3336",
      partial: "chat_sends/destination", locals: hash_including(state: :sent, sent: hash_including("slug" => "count")))
  end
end
