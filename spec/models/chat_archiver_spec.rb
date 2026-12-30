require "rails_helper"

RSpec.describe ChatArchiver do
  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:project) { hosts(:local).projects.create!(key: "app", directory:) }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3.6:35b", enabled: true) }

  after { FileUtils.rm_rf(directory) }

  def chat_at(time, **attributes)
    project.chats.create!(llm_model: model, title: "Chat", last_message_at: time, **attributes)
  end

  # The project's KEEP most recent chats, which are never archived
  def fill_kept(ago: 1.day)
    Array.new(described_class::KEEP) { chat_at(ago.ago) }
  end

  describe ".archive_stale!" do
    it "archives a chat idle for a week, past the project's 25 most recent" do
      stale = chat_at(8.days.ago)
      kept = fill_kept(ago: 7.days)

      expect(described_class.archive_stale!(project)).to eq(1)
      expect(stale.reload).to be_archived
      expect(kept.map(&:reload)).to all(satisfy { !it.archived? })
    end

    it "keeps the 25 most recent, however long they've been idle" do
      chats = Array.new(described_class::KEEP) { chat_at(1.year.ago) }

      expect(described_class.archive_stale!(project)).to eq(0)
      expect(chats.map(&:reload)).to all(satisfy { !it.archived? })
    end

    it "keeps a chat used within the week" do
      fill_kept(ago: 1.day)
      recent = chat_at(6.days.ago)

      described_class.archive_stale!(project)
      expect(recent.reload).not_to be_archived
    end

    it "doesn't count archived chats among the 25 kept" do
      older = chat_at(20.days.ago)
      Array.new(described_class::KEEP - 1) { chat_at(1.day.ago) }
      chat_at(1.day.ago, archived_at: 1.day.ago)

      described_class.archive_stale!(project)
      expect(older.reload).not_to be_archived
    end

    it "keeps chats whose model is replying or waiting on me" do
      generating = chat_at(30.days.ago, status: "generating")
      waiting = chat_at(30.days.ago, status: "waiting")
      fill_kept

      described_class.archive_stale!(project)
      expect([generating, waiting].map(&:reload)).to all(satisfy { !it.archived? })
    end

    it "archives interrupted and failed chats" do
      interrupted = chat_at(30.days.ago, status: "interrupted")
      failed = chat_at(30.days.ago, status: "failed", error: "Boom")
      fill_kept

      expect(described_class.archive_stale!(project)).to eq(2)
      expect([interrupted, failed].map(&:reload)).to all(be_archived)
    end

    it "keeps a chat with a wait set" do
      waiting = chat_at(30.days.ago)
      ChatWait.start!(chat: waiting, note: "Check CI", minutes: 60 * 24 * 30)
      fill_kept

      described_class.archive_stale!(project)
      expect(waiting.reload).not_to be_archived
    end

    it "archives a stale draft, by when it was started" do
      draft = travel_to(9.days.ago) { project.chats.create!(llm_model: model, draft: true) }
      fill_kept

      described_class.archive_stale!(project)
      expect(draft.reload).to be_archived
    end
  end

  describe ".run!" do
    it "archives each project's stale chats" do
      stale = chat_at(8.days.ago)
      fill_kept
      expect(described_class.run!).to eq(1)
      expect(stale.reload).to be_archived
    end
  end

  describe "agents" do
    it "archives a parent with its children, and never a child on its own" do
      fill_kept(ago: 7.days)
      parent = chat_at(9.days.ago)
      child = chat_at(9.days.ago, parent:)

      expect(described_class.stale(project)).to contain_exactly(parent)
      described_class.archive_stale!(project)
      expect(child.reload).to be_archived
    end

    it "keeps a parent while any of its children is in use" do
      fill_kept(ago: 7.days)
      parent = chat_at(9.days.ago)
      child = chat_at(1.day.ago, parent:)
      expect(described_class.stale(project)).to be_empty

      child.update!(last_message_at: 9.days.ago, status: "generating")
      expect(described_class.stale(project)).to be_empty
      child.update!(status: "idle")
      expect(described_class.stale(project)).to contain_exactly(parent)
    end
  end
end
