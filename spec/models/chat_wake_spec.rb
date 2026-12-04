require "rails_helper"

RSpec.describe ChatWake do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create! }
  let(:instance) { Rbbot::Resident.instance }

  def wake(content = "Deployed", **options)
    described_class.new(instance:, chat_id: chat.id, content:, url: ChatWake::URL, **options)
  end

  it "posts the message to the server, with a wake token for the chat" do
    request = stub_request(:post, ChatWake::URL).with do |sent|
      body = JSON.parse(sent.body)
      body["content"] == "Deployed" && Chat.find_by_token_for(:wake, body["token"]) == chat
    end.to_return(status: 201, body: {message: {id: 1}}.to_json)

    expect(wake.deliver!).to eq("message" => {"id" => 1})
    expect(request).to have_been_requested
  end

  it "tries again while the server's coming up, then gives up, saying so" do
    stub_const("ChatWake::INTERVAL", 0)
    stub_request(:post, ChatWake::URL).to_raise(Errno::ECONNREFUSED).then.to_return(status: 201, body: "{}")
    expect(wake.deliver!).to eq({})

    stub_request(:post, ChatWake::URL).to_raise(Errno::ECONNREFUSED)
    expect { wake(wait: 0).deliver! }.to raise_error(ChatWake::Error, /didn't answer for 0 seconds/)
  end

  it "says what the server said when it turns the message away" do
    stub_request(:post, ChatWake::URL).to_return(status: 409, body: {error: "This chat is archived."}.to_json)
    expect { wake.deliver! }.to raise_error(ChatWake::Error, /answered 409: .*archived/)
  end

  it "won't send to another overbee's chat, a chat there isn't, or nothing" do
    expect { described_class.new(instance: "0123456789ab", chat_id: chat.id, content: "Hi").deliver! }
      .to raise_error(ChatWake::Error, /another overbee's/)
    expect { described_class.new(instance:, chat_id: 0, content: "Hi").deliver! }.to raise_error(ChatWake::Error, "There's no chat 0 here.")
    expect { wake(" \n").deliver! }.to raise_error(ChatWake::Error, "There's nothing to send.")
  end
end
