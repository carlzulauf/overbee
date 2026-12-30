require "rails_helper"

RSpec.describe ChatNotification do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(title: "Fix the pipeline", status: "idle", notify_when_done: true) }

  def notification = described_class.new(chat.reload)

  describe "#due?" do
    it "is due once the model's done and idle" do
      expect(notification).to be_due
    end

    it "isn't, unless the chat has Notify when done on, which a new chat doesn't" do
      expect(project.chats.create!.notify_when_done).to be(false)
      chat.update!(notify_when_done: false)
      expect(notification).not_to be_due
    end

    it "isn't while there's more to come: a reply going, a queued message, a wait" do
      chat.update!(status: "generating")
      expect(notification).not_to be_due
      chat.update!(status: "idle")
      chat.queued_messages.create!(content: "And then this")
      expect(notification).not_to be_due
      chat.queued_messages.destroy_all
      chat.waits.create!(note: "CI", wake_at: 10.minutes.from_now)
      expect(notification).not_to be_due
    end

    it "is due when the reply failed, but not when it was interrupted" do
      chat.update!(status: "failed", error: "The model couldn't be reached.")
      expect(notification).to be_due
      chat.update!(status: "interrupted", error: nil)
      expect(notification).not_to be_due
    end

    it "isn't for an archived chat" do
      chat.update!(archived_at: Time.current)
      expect(notification).not_to be_due
    end
  end

  describe "#attributes" do
    it "has the chat's title, its project, the start of the model's last reply, and the chat's path" do
      chat.messages.create!(role: "user", content: "Fix it")
      chat.messages.create!(role: "assistant", content: "**Fixed** the `pipeline`. #{"More. " * 40}")
      attributes = notification.attributes
      expect(attributes[:"data-title"]).to eq("Fix the pipeline")
      expect(attributes[:"data-body"]).to start_with("Done in app: Fixed the pipeline. More.")
      expect(attributes[:"data-body"].length).to be <= "Done in app: ".length + described_class::EXCERPT_LENGTH
      expect(attributes[:"data-url"]).to eq("/hosts/#{project.host.name}/projects/app/chats/#{chat.id}")
      expect(attributes[:"data-tag"]).to eq("chat-#{chat.id}")
      expect(attributes[:"data-id"]).to be_present
    end

    it "says why a reply failed" do
      chat.update!(status: "failed", error: "The model couldn't be reached.")
      expect(notification.attributes[:"data-body"]).to eq("Failed in app: The model couldn't be reached.")
    end
  end

  describe ".deliver_if_due" do
    it "broadcasts the notify action on the notifications stream, only when it's due" do
      allow(Turbo::StreamsChannel).to receive(:broadcast_action_to)
      described_class.deliver_if_due(chat)
      expect(Turbo::StreamsChannel).to have_received(:broadcast_action_to)
        .with(:notifications, action: :notify, target: nil, attributes: hash_including("data-title": "Fix the pipeline")).once

      chat.update!(status: "generating")
      described_class.deliver_if_due(chat)
      expect(Turbo::StreamsChannel).to have_received(:broadcast_action_to).with(:notifications, any_args).once
    end
  end

  it "isn't due while any of the chat's agents is working, whose report will wake it" do
    child = project.chats.create!(title: "Route audit", parent: chat, status: "generating")
    expect(notification).not_to be_due
    child.update!(status: "idle")
    expect(notification).to be_due
  end
end
