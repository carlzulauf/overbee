require "rails_helper"

RSpec.describe Message do
  let(:chat) { hosts(:local).projects.create!(key: "app", directory: "/src/app").chats.create! }

  it "says who compacted the chat when a model server did, and how, and is never still being written" do
    chat.messages.create!(role: "user", content: "Hi")
    mine = chat.messages.create!(role: "compaction", llm_model_name: "qwen3:30b")
    expect(mine).to have_attributes(compacting?: true, server_compaction?: false, compacted_by: nil)

    server = chat.messages.create!(role: "compaction", content: "Summary",
      compaction_details: {"by" => "Claude Code", "trigger" => "auto", "pre_tokens" => 367_392, "post_tokens" => 4008})
    expect(server).to have_attributes(compacting?: false, server_compaction?: true, compacted_by: "Claude Code automatically, at 367k tokens")
    server.compaction_details = {"by" => "Claude Code", "trigger" => "manual"}
    expect(server.compacted_by).to eq("Claude Code")
  end

  it "gives the model the compaction in context first, then the rest as they came" do
    kept = chat.messages.create!(role: "assistant", content: "Kept")
    compaction = chat.messages.create!(role: "compaction", content: "Summary", compaction_details: {"by" => "Claude Code"})
    after = chat.messages.create!(role: "assistant", content: "After")

    expect(chat.messages.in_context.in_context_order).to eq([compaction, kept, after])
  end

  it "shows the reply's rate and context, warning past 80%" do
    message = chat.messages.build(role: "assistant")
    expect(message.stats).to be_nil

    message.assign_attributes(tokens_per_second: 41.4, context_tokens: 12288, context_length: 131072)
    expect(message.stats).to eq("41 tok/s · 12k / 128k")
    expect(message).not_to be_context_warning

    message.assign_attributes(tokens_per_second: nil, context_tokens: 110000, context_length: nil)
    expect(message.stats).to eq("110k")
    message.context_length = 131072
    expect(message).to be_context_warning
  end

  it "goes to RubyLLM with its tool calls, followed by their results" do
    message = chat.messages.create!(role: "assistant", content: "Let me look")
    message.tool_calls.create!(call_id: "call_1", name: "execute_ruby", arguments: {"code" => "puts 1"}, status: "done", result: "1")
    message.tool_calls.create!(call_id: "call_2", name: "read_file", arguments: {"path" => "x"}, status: "waiting")

    first, result = message.to_llm
    expect(first).to have_attributes(role: :assistant, content: "Let me look")
    expect(first.tool_calls.values.map { |call| [call.id, call.name, call.arguments] })
      .to eq([["call_1", "execute_ruby", {"code" => "puts 1"}], ["call_2", "read_file", {"path" => "x"}]])
    expect(result).to have_attributes(role: :tool, content: "1", tool_call_id: "call_1")
  end
end
