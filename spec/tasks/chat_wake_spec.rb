require "rails_helper"
require "rake"

RSpec.describe "rake chat:wake" do
  let(:chat) { hosts(:local).projects.create!(key: "app", directory: "/src/app").chats.create! }

  before(:all) { Rails.application.load_tasks unless Rake::Task.task_defined?("chat:wake") }

  def wake(input, env)
    task = Rake::Task["chat:wake"]
    task.reenable
    stub_const("ENV", ENV.to_h.merge(env))
    allow($stdin).to receive(:read).and_return(input)
    task.invoke
  end

  it "sends what's on stdin to the chat it's given, on this overbee" do
    stub_request(:post, ChatWake::URL).to_return(status: 201, body: {message: {id: 1}}.to_json)
    expect { wake("The deploy succeeded", "INSTANCE" => Rbbot::Resident.instance, "CHAT" => chat.id.to_s) }
      .to output("Sent to chat #{chat.id}\n").to_stdout
    expect(WebMock).to have_requested(:post, ChatWake::URL).with { JSON.parse(it.body)["content"] == "The deploy succeeded" }
  end

  it "fails, saying why, for another overbee's chat" do
    expect { wake("Hi", "INSTANCE" => "0123456789ab", "CHAT" => chat.id.to_s) }
      .to raise_error(SystemExit).and output(/chat:wake: That chat is another overbee's/).to_stderr
  end
end
