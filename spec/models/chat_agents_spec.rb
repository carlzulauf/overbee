require "rails_helper"

# What a chat keeps for its agents, and an agent for its parent (see
# doc/ongoing/sub-agents/index.html): who each message is from, who a turn's for,
# and the family archived together
RSpec.describe Chat do
  include ActiveJob::TestHelper

  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3.6:35b", enabled: true) }
  let(:parent) { project.chats.create!(llm_model: model, title: "Migrate billing") }
  let(:child) { project.chats.create!(llm_model: model, parent:, title: "Route audit") }

  describe "origins" do
    it "finds who a message is from by its content, unless it's told" do
      chat = project.chats.create!(llm_model: model)
      chat.ask!("Fix the flaky spec")
      expect(chat.messages.last.origin).to eq("me")
      expect(chat.reload.turn_origin).to eq("me")

      chat.update!(status: "idle")
      chat.ask!("#{Chat::SENT_BY_OVERBEE} The wait you set is over.")
      expect(chat.messages.last.origin).to eq("overbee")
      expect(chat.reload.turn_origin).to eq("me")
    end

    it "makes a turn the parent's, and one with my message in it both of ours" do
      child.ask!("Audit the routes", origin: "parent")
      expect(child.reload).to have_attributes(turn_origin: "parent", turn_for_parent?: true)

      child.queue!("Skip the admin ones")
      child.steer!(child.queued_messages.sole)
      expect(child.reload.turn_origin).to eq("both")
      expect(child.messages.last.origin).to eq("me")
    end

    it "sends messages queued together as from both" do
      child.update!(status: "generating")
      child.queue!("From me")
      child.deliver!("From the parent", origin: "parent")
      child.update!(status: "idle")
      child.send_queued!
      expect(child.messages.last).to have_attributes(origin: "both", content: "From me\n\nFrom the parent")
      expect(child.reload.turn_for_parent?).to be(true)
    end

    it "answers an agent's question with my message or the parent's, but not overbee's" do
      child.update!(awaiting_parent: true)
      child.ask!("#{Chat::SENT_BY_OVERBEE} The wait you set is over.")
      expect(child.reload.awaiting_parent?).to be(true)
      child.update!(status: "idle")
      child.ask!("Yes, the admin ones too")
      expect(child.reload.awaiting_parent?).to be(false)
    end
  end

  describe "#deliver!" do
    it "starts a reply in a chat whose last one failed, which queue! leaves queued" do
      parent.update!(status: "failed", error: "The server went away.")
      parent.queue!("Mine")
      expect(parent.reload.status).to eq("failed")
      parent.deliver!("An agent's report")
      expect(parent.reload.status).to eq("generating")
      expect(parent.messages.last.content).to eq("Mine\n\nAn agent's report")
    end
  end

  it "gives a child none of its project's connectors by itself" do
    connector = Connector.create!(name: "monday", url: "https://mcp.monday.test/mcp", status: "connected")
    project.update!(connector_ids: [connector.id])
    expect(project.chats.create!(llm_model: model).connector_ids).to eq([connector.id])
    expect(child.connector_ids).to eq([])
  end

  describe "archiving" do
    it "archives and unarchives a parent's children with it" do
      child.waits.create!(note: "CI", wake_at: 10.minutes.from_now)
      parent.archive!
      expect(child.reload).to be_archived
      expect(child.pending_wait).to be_nil

      parent.unarchive!
      expect(child.reload).not_to be_archived
    end
  end

  describe "#agents_note" do
    it "names the agents still working, or waiting for an answer, for after a compaction" do
      expect(parent.agents_note).to be_nil
      agent = child
      agent.update!(status: "generating")
      project.chats.create!(llm_model: model, parent:, title: "Changelog", awaiting_parent: true)
      expect(parent.agents_note).to eq("Your agents still working: `route-audit`; waiting for your answer: `changelog`.")
    end
  end

  describe ".top_level" do
    it "lists the sidebar's chats: those without a parent, and children whose parent's archived without them" do
      orphan_parent = project.chats.create!(llm_model: model, title: "Old", archived_at: Time.current)
      orphan = project.chats.create!(llm_model: model, parent: orphan_parent, title: "Kept")
      expect(project.chats.active.top_level).to contain_exactly(parent, orphan)
      expect(child).to be_nested
      expect(orphan).not_to be_nested
    end
  end
end
