require "rails_helper"

RSpec.describe ChatReplyJob do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(title: "Fix the pipeline", status: "generating", notify_when_done: true) }

  it "notifies, if it's due, once the reply's over and what was queued has gone (see ChatNotification)" do
    reply = instance_double(ChatReply, run: nil)
    allow(ChatReply).to receive(:new).and_return(reply)
    allow(reply).to receive(:run) { chat.update!(status: "idle") }
    allow(ChatNotification).to receive(:deliver_if_due)

    described_class.perform_now(chat.id)

    expect(reply).to have_received(:run).ordered
    expect(ChatNotification).to have_received(:deliver_if_due).with(having_attributes(id: chat.id)).ordered
  end
end
