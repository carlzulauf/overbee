require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe ChatChannel, type: :channel do
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }
  let(:chat) { hosts(:local).projects.create!(key: "app", directory: "/src/app").chats.create!(llm_model: model, title: "Lint it") }

  before { stub_connection current_user: cli_user }

  it "streams a chat by its slug, and rejects one that's unknown" do
    subscribe slug: chat.slug
    expect(subscription).to be_confirmed
    expect(subscription).to have_stream_for(chat)
    subscribe slug: "nope"
    expect(subscription).to be_rejected
  end

  it "broadcasts each message, the chat's status and a script's output as JSON, versioned" do
    message = chat.messages.create!(role: "assistant", content: "Hi")
    expect { message.broadcast_replace }.to have_broadcasted_to(chat).from_channel(ChatChannel)
      .with(hash_including("type" => "message", "message" => hash_including("id" => message.id, "content" => "Hi", "version" => message.broadcast_version)))
    expect { chat.broadcast_status }.to have_broadcasted_to(chat).from_channel(ChatChannel)
      .with(hash_including("type" => "status", "chat" => hash_including("slug" => "lint-it", "status" => "idle")))
    call = message.tool_calls.create!(call_id: "c1", name: "execute_ruby", arguments: { code: "puts 1" }, status: "running")
    expect { call.broadcast_live_output("1\n") }.to have_broadcasted_to(chat).from_channel(ChatChannel)
      .with(hash_including("type" => "output", "tool_call_id" => call.id, "output" => "1\n"))
    expect { chat.update!(auto_run: true) }.to have_broadcasted_to(chat).from_channel(ChatChannel)
      .with(hash_including("type" => "status", "chat" => hash_including("auto_run" => true)))
  end
end
