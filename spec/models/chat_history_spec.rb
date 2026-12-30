require "rails_helper"

RSpec.describe ChatHistory do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create! }
  let!(:messages) { Array.new(20) { |i| chat.messages.create!(role: i.even? ? "user" : "assistant", content: "Message #{i}") } }

  before { stub_const("ChatHistory::PAGE", 8) }

  def contents(history) = history.messages.map(&:content)

  it "has the last page of messages, oldest first, and more before them" do
    history = ChatHistory.new(chat)
    expect(contents(history)).to eq((12..19).map { "Message #{it}" })
    expect(history).to be_older
    expect(history.older_cursor).to eq(messages[12].id)
  end

  it "has the page before a message, until there's nothing before it" do
    history = ChatHistory.new(chat, before: messages[12].id.to_s)
    expect(contents(history)).to eq((4..11).map { "Message #{it}" })
    expect(history).to be_older

    history = ChatHistory.new(chat, before: messages[4].id)
    expect(contents(history)).to eq((0..3).map { "Message #{it}" })
    expect(history).not_to be_older
  end

  it "has a short chat whole" do
    chat.messages.where(id: messages[3].id..).delete_all
    history = ChatHistory.new(chat)
    expect(contents(history)).to eq((0..2).map { "Message #{it}" })
    expect(history).not_to be_older
    expect(contents(ChatHistory.new(chat, at: "message_#{messages[1].id}"))).to eq((0..2).map { "Message #{it}" })
  end

  it "has everything from the message or tool call a link names, and never less than the last page" do
    history = ChatHistory.new(chat, at: "message_#{messages[5].id}")
    expect(contents(history)).to eq((5..19).map { "Message #{it}" })
    expect(history).to be_older

    call = messages[2].tool_calls.create!(call_id: "c1", name: "read_file", arguments: {"path" => "a.rb"}, status: "done")
    expect(contents(ChatHistory.new(chat, at: "tool_call_#{call.id}")).first).to eq("Message 2")

    expect(contents(ChatHistory.new(chat, at: "message_#{messages[18].id}")).size).to eq(ChatHistory::PAGE)
  end

  it "ignores a link to something not in the chat" do
    other = project.chats.create!.messages.create!(role: "user", content: "Elsewhere")
    expect(contents(ChatHistory.new(chat, at: "message_#{other.id}")).size).to eq(ChatHistory::PAGE)
    expect(contents(ChatHistory.new(chat, at: "nonsense_#{messages[0].id}")).size).to eq(ChatHistory::PAGE)
  end

  it "is empty for a chat without messages" do
    history = ChatHistory.new(project.chats.create!)
    expect(history.messages).to be_empty
    expect(history).not_to be_older
  end
end
