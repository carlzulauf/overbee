require "rails_helper"
require "support/claude_stubs"

RSpec.describe Chat do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }

  def new_chat(**attributes)
    project.chats.create!(llm_model: model, **attributes)
  end

  it "keeps its model's name, and keeps going when the model's server is deleted" do
    chat = new_chat
    expect(chat.llm_model_name).to eq("qwen3:30b")
    expect(chat.usable_model).to eq(model)

    server.destroy
    expect(chat.reload).to have_attributes(llm_model: nil, llm_model_name: "qwen3:30b", usable_model: nil)
  end

  it "can't be used with a model that's disabled" do
    chat = new_chat
    model.update!(enabled: false)
    expect(chat.reload.usable_model).to be_nil
  end

  describe "#ask!" do
    it "adds my message, is titled by the first, and starts the reply" do
      chat = new_chat
      message = nil
      expect { message = chat.ask!("  How many\nRuby files are there?  " + "x" * 100) }.to have_enqueued_job(ChatReplyJob).with(chat.id)

      expect(message).to have_attributes(role: "user", chat: chat)
      expect(chat.reload).to have_attributes(status: "generating", last_message_at: be_present)
      expect(chat.title).to start_with("How many Ruby files are there? xxx")
      expect(chat.title.length).to eq(Chat::TITLE_LENGTH)
      expect(project.reload.accessed_at).to be_within(1.second).of(Time.current)

      chat.ask!("Another")
      expect(chat.reload.title).to start_with("How many")
    end

    it "rejects tool calls still waiting on me, so the conversation can go on" do
      chat = new_chat(status: "waiting")
      reply = chat.messages.create!(role: "assistant")
      call = reply.tool_calls.create!(call_id: "call_1", name: "execute_ruby", arguments: {code: "puts 1"}, status: "waiting")

      chat.ask!("Never mind")
      expect(call.reload).to have_attributes(status: "stopped", result: "I sent a message instead of answering.")
    end

    it "sends what's queued first, in the same message" do
      chat = new_chat(status: "interrupted")
      chat.queued_messages.create!(content: "First")
      expect(chat.ask!("Second").content).to eq("First\n\nSecond")
      expect(chat.queued_messages).to be_empty
      expect(chat.title).to eq("First Second")
    end
  end

  describe "#compact!" do
    it "adds a compaction, with my instructions, and starts it as a reply, leaving what's queued queued" do
      chat = new_chat(status: "interrupted", claude_session_id: "abc")
      chat.messages.create!(role: "user", content: "Hi")
      chat.queued_messages.create!(content: "Later")
      compaction = nil
      expect { compaction = chat.compact!(" Keep the paths ") }.to have_enqueued_job(ChatReplyJob).with(chat.id)

      expect(compaction).to have_attributes(role: "compaction", content: "", instructions: "Keep the paths", llm_model_name: "qwen3:30b")
      expect(compaction).to be_compacting
      expect(chat.reload).to have_attributes(status: "generating", claude_session_id: "abc")
      expect(chat.queued_messages.map(&:content)).to eq(["Later"])
    end

    it "keeps what triggered it, and the estimate then, when it wasn't me" do
      chat = new_chat
      chat.messages.create!(role: "user", content: "x" * 300)
      expect(chat.compact!).to have_attributes(trigger: "manual", trigger_tokens: nil, summarizer_model: nil)
      chat.abandon_compaction!
      chat.update!(status: "idle")
      expect(chat.compact!(trigger: "mid_reply")).to have_attributes(trigger: "mid_reply", trigger_tokens: 100)
    end

    describe "its summarizer" do
      let(:model) { server.llm_models.create!(model_id: "small", enabled: true, context_length: 32_768) }
      let!(:big) { server.llm_models.create!(model_id: "big", enabled: true, context_length: 1_000_000) }
      let(:chat) { new_chat }

      before do
        chat.messages.create!(role: "user", content: "Hi")
        chat.messages.create!(role: "assistant", content: "Hello", llm_model_name: "big", output_tokens: 5, context_tokens: 100_000)
      end

      it "is the model that wrote the last reply, when the chat's moved to one the conversation doesn't fit" do
        compaction = chat.compact!
        expect(compaction).to have_attributes(summarizer_model: big, llm_model_name: "big")
        expect(chat.reply_model).to eq(big)
        big.update!(enabled: false)
        expect(chat.reply_model).to eq(model)
      end

      it "is the chat's own model when the conversation fits it, or no other does" do
        chat.messages.last.update!(context_tokens: 1_000)
        expect(chat.compaction_summarizer).to eq(model)
        chat.messages.last.update!(context_tokens: 990_000)
        expect(chat.compaction_summarizer).to eq(model)
        expect(chat.compact!).to have_attributes(summarizer_model: nil, llm_model_name: "small")
      end

      it "is replied to through claude when it's on a Claude server, whatever the chat's model" do
        opus = claude_model(claude_server, model_id: "claude-opus-5-5")
        chat.messages.last.update!(llm_model_name: "claude-opus-5-5")
        chat.compact!
        expect(chat.reply_model).to eq(opus)
        expect_any_instance_of(ClaudeReply).to receive(:run)
        ChatReplyJob.perform_now(chat.id)
      end
    end

    it "is what /compact does, from #ask!, with no instructions when it's alone" do
      chat = new_chat
      chat.messages.create!(role: "user", content: "Hi")
      expect(chat.ask!("/compact")).to have_attributes(role: "compaction", instructions: nil, trigger: "manual")
      expect(Compaction.command("/compacted")).to be_nil
      expect(Compaction.command("Please /compact")).to be_nil
      expect(Compaction.command("/compact\nfocus on\nthe tests")).to eq("focus on\nthe tests")
    end

    it "won't compact a chat that's busy, archived, on a model it can't use, or with nothing new" do
      chat = new_chat
      expect { chat.compact! }.to raise_error(Chat::CompactionError, "There's nothing to compact yet.")
      chat.messages.create!(role: "user", content: "Hi")
      chat.update!(status: "waiting")
      expect { chat.compact! }.to raise_error(Chat::CompactionError, /Wait until/)
      chat.update!(status: "idle", archived_at: Time.current)
      expect { chat.compact! }.to raise_error(Chat::CompactionError, /archived/)
      chat.update!(archived_at: nil)
      model.update!(enabled: false)
      expect { chat.reload.compact! }.to raise_error(Chat::CompactionError, /Pick another model/)
      model.update!(enabled: true)

      compaction = chat.reload.compact!
      compaction.update!(content: "Summary")
      chat.compacted!(compaction)
      expect { chat.compact! }.to raise_error(Chat::CompactionError, "There's nothing to compact yet.")
      expect(chat.messages.where(role: "compaction").count).to eq(1)
    end

    it "compacts what came before it once it's written, keeping the messages searchable, and the summary out of search" do
      chat = new_chat(activated_skills: ["tidy"], claude_session_id: "abc", claude_session_message_id: 1, claude_session_cost_usd: 0.5)
      said = chat.messages.create!(role: "user", content: "the frobnicator")
      compaction = chat.compact!
      compaction.update!(content: "We discussed the frobnicator and the widget")
      chat.compacted!(compaction)

      expect(said.reload).to be_compacted
      expect(compaction.reload).to have_attributes(compacted: false, compacting?: false)
      expect(chat.reload).to have_attributes(status: "idle", activated_skills: [], claude_session_id: nil, claude_session_message_id: nil,
        claude_session_cost_usd: nil)
      expect(chat.messages.in_context).to eq([compaction])
      expect(HistorySearch.new("frobnicator").hits(limit: 10).map(&:record)).to eq([said])
      expect(HistorySearch.new("widget").hits(limit: 10)).to be_empty
    end
  end

  describe "#context_estimate and #compaction_due?" do
    let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true, context_length: 32_768, auto_compact_at: 1_000) }

    it "estimates every message in context from its characters, with no reply counted yet" do
      chat = new_chat
      chat.messages.create!(role: "user", content: "x" * 300)
      reply = chat.messages.create!(role: "assistant", content: "y" * 150)
      reply.tool_calls.create!(call_id: "c1", name: "read_file", arguments: {"path" => "a"}, result: "z" * 1_000)
      expect(chat.context_estimate).to eq(LlmModel.estimate_tokens(300 + 150 + {"path" => "a"}.to_json.length + 1_000))
      expect(chat.context_estimate(adding: "w" * 30)).to eq(chat.context_estimate + 10)
    end

    it "takes the last reply's count, and adds its results and what's come since" do
      chat = new_chat
      chat.messages.create!(role: "user", content: "x" * 30_000)
      reply = chat.messages.create!(role: "assistant", content: "Reading", output_tokens: 10, context_tokens: 900)
      reply.tool_calls.create!(call_id: "c1", name: "read_file", arguments: {}, result: "z" * 300)
      chat.messages.create!(role: "user", content: "w" * 600)
      expect(chat.context_estimate).to eq(900 + 100 + 200)
    end

    it "is due at the threshold, unless it's off for the chat or the model, or the chat's just been compacted" do
      chat = new_chat
      chat.messages.create!(role: "user", content: "Hi")
      chat.messages.create!(role: "assistant", content: "Hello", output_tokens: 5, context_tokens: 990)
      expect(chat.compaction_due?).to be(false)
      expect(chat.compaction_due?(adding: "x" * 30)).to be(true)

      chat.update!(auto_compact: false)
      expect(chat.compaction_due?(adding: "x" * 30)).to be(false)
      chat.update!(auto_compact: true)
      model.update!(auto_compact: false)
      expect(chat.reload.compaction_due?(adding: "x" * 30)).to be(false)
      model.update!(auto_compact: true, auto_compact_at: nil, context_length: nil)
      expect(chat.reload.compaction_due?(adding: "x" * 300_000)).to be(false)
      model.update!(auto_compact_at: 1_000, context_length: 32_768)

      chat.reload.compact!.update!(content: "x" * 30_000)
      chat.compacted!(chat.messages.last)
      expect(chat.compaction_due?).to be(false)
      chat.messages.create!(role: "user", content: "Go on")
      expect(chat.compaction_due?).to be(true)
    end
  end

  describe "carrying on after a compaction mid-reply" do
    let(:chat) { new_chat }

    def compacted_mid_reply(trigger: "mid_reply")
      chat.update!(status: "idle")
      compaction = chat.compact!(trigger: trigger)
      compaction.update!(content: "Summary.")
      chat.compacted!(compaction)
      chat.reload
    end

    before do
      chat.messages.create!(role: "user", content: "Read every file")
      chat.messages.create!(role: "user", content: "#{Chat::SENT_BY_OVERBEE} overbee restarted")
      chat.messages.create!(role: "assistant", content: "Reading", output_tokens: 5)
    end

    it "carries on, with my last message, not overbee's, and what's queued meanwhile" do
      chat.queued_messages.create!(content: "And the tests")
      # the compaction's reply, and the one that carries on
      expect { compacted_mid_reply }.to have_enqueued_job(ChatReplyJob).with(chat.id).twice

      expect(chat.status).to eq("generating")
      note = chat.messages.last
      expect(note).to have_attributes(role: "user", compacted: false)
      expect(note.content).to start_with("And the tests\n\n#{Chat::SENT_BY_OVERBEE} The conversation was compacted while you were replying, as it neared")
        .and end_with("<my_last_message>\nRead every file\n</my_last_message>")
      expect(chat.queued_messages).to be_empty
    end

    it "says when it outgrew the context, and cuts a long message of mine" do
      chat.messages.create!(role: "user", content: "a" * 9_000 + "b" * 9_000)
      chat.messages.create!(role: "assistant", content: "On it", output_tokens: 5)
      compacted_mid_reply(trigger: "overflow")

      note = chat.messages.last.content
      expect(note).to include("as it outgrew the model's context", "a" * 8_000 + "\n[… 2000 characters cut …]\n" + "b" * 8_000)
      expect(note).not_to include("a" * 8_001)
    end

    it "doesn't carry on after a manual compaction" do
      chat.compact!.update!(content: "Summary.")
      chat.compacted!(chat.messages.last)
      expect(chat.reload).to have_attributes(status: "idle")
    end

    it "stops, rather than go round in a circle, when it's compacted twice in a row without a reply of the model's" do
      compacted_mid_reply
      chat.messages.last.update!(content: "Go on")
      chat.messages.create!(role: "assistant", content: "", output_tokens: nil)
      compacted_mid_reply

      expect(chat).to have_attributes(status: "failed", error: start_with("The chat was compacted twice in a row without the model getting anywhere"))
    end
  end

  describe "#close_open_tool_calls" do
    it "shows their messages again, with them stopped, once that's committed" do
      chat = new_chat(status: "generating")
      message = chat.messages.create!(role: "assistant", content: "")
      call = message.tool_calls.create!(call_id: "c1", name: "execute_ruby", arguments: {"code" => "puts 1"})
      before = ActionCable.server.pubsub.broadcasts(chat.to_gid_param).size
      broadcasts = -> { ActionCable.server.pubsub.broadcasts(chat.to_gid_param).drop(before) }
      inside = nil
      Chat.transaction do
        chat.close_open_tool_calls("The reply failed before it ran.")
        inside = broadcasts.call.size
      end
      expect(inside).to eq(0)
      expect(JSON.parse(broadcasts.call.sole)).to include(%(action="replace" target="message_#{message.id}"), "stopped")
      expect(call.reload).to have_attributes(status: "stopped", result: "The reply failed before it ran.")
      expect { chat.close_open_tool_calls("Again") }.not_to have_broadcasted_to(chat.to_gid_param)
    end
  end

  describe "queued messages" do
    let(:chat) { new_chat(status: "generating") }

    it "waits while the model replies, then sends every one together, in order" do
      expect { chat.queue!("Lint it") }.not_to have_enqueued_job(ChatReplyJob)
      expect { chat.queue!("And test it") }.to have_broadcasted_to(chat.to_gid_param)
        .with(a_string_including(%(action="append" target="queued_chat_#{chat.id}"), "Queued", "And test it"))
      expect(chat.reload.status).to eq("generating")
      expect(chat.messages).to be_empty

      chat.update!(status: "idle")
      expect { chat.send_queued! }.to have_enqueued_job(ChatReplyJob).with(chat.id)
        .and have_broadcasted_to(chat.to_gid_param).twice.with(a_string_including(%(action="remove" target="queued_message_)))
      expect(chat.messages.sole).to have_attributes(role: "user", content: "Lint it\n\nAnd test it")
      expect(chat.reload.status).to eq("generating")
      expect(chat.queued_messages).to be_empty

      expect { chat.send_queued! }.not_to change(Message, :count)
    end

    it "goes straight away if the reply ended as it was queued" do
      chat.update!(status: "idle")
      chat.queue!("Lint it")
      expect(chat.messages.sole.content).to eq("Lint it")
      expect(chat.queued_messages).to be_empty
    end

    it "stays queued while a call waits on me, or after the reply's stopped or failed" do
      chat.queue!("Lint it")
      %w[waiting interrupted failed].each do |status|
        chat.update!(status: status)
        expect { chat.send_queued! }.not_to change(Message, :count)
      end
      expect(chat.queued_messages.count).to eq(1)
    end

    it "is given to the reply that's going, once, as my message in the chat" do
      queued = chat.queue!("Lint it")
      handed = nil
      message = nil
      expect { message = chat.steer!(queued) { handed = it } }
        .to have_broadcasted_to(chat.to_gid_param).with(a_string_including(%(action="remove" target="queued_message_#{queued.id}")))
        .and have_broadcasted_to(chat.to_gid_param).with(a_string_including(%(action="append"), "Lint it"))
      expect(handed).to eq(message)
      expect(chat.messages.sole).to have_attributes(id: message.id, role: "user", content: "Lint it")
      expect(chat.queued_messages).to be_empty
      expect(chat.reload.status).to eq("generating")

      expect(chat.steer!(queued)).to be_nil
      expect(chat.messages.count).to eq(1)
    end

    it "isn't given to the reply once I've cancelled it, or when the reply can't take it" do
      cancelled = chat.queue!("Lint it")
      cancelled.destroy!
      expect(chat.steer!(cancelled) { raise "not handed over" }).to be_nil

      queued = chat.queue!("Test it")
      expect { chat.steer!(queued) { raise IOError, "claude's gone" } }.to raise_error(IOError)
      expect(chat.queued_messages.sole.content).to eq("Test it")
      expect(chat.messages).to be_empty
    end

    it "is sent once the reply's job has ended" do
      chat.queue!("Lint it")
      allow_any_instance_of(ChatReply).to receive(:run) { chat.update!(status: "idle") }
      expect { ChatReplyJob.perform_now(chat.id) }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      expect(chat.messages.sole.content).to eq("Lint it")
    end
  end

  describe "drafts" do
    let(:draft) { new_chat(draft: true) }

    it "keeps its messages queued, unsent, titled by the first" do
      expect {
        draft.add_to_draft!("Lint the pipelines")
        draft.add_to_draft!("Then fix what fails")
      }.not_to have_enqueued_job(ChatReplyJob)

      expect(draft.reload).to have_attributes(status: "idle", title: "Lint the pipelines", slug: "lint-the-pipelines")
      expect(draft.queued_messages.map(&:content)).to eq(["Lint the pipelines", "Then fix what fails"])
      expect(draft.messages).to be_empty
      draft.send_queued!
      expect(draft.reload.messages).to be_empty
      expect(draft.not_compactable).to eq("Start the draft first.")
    end

    it "is titled Draft until it has a message" do
      expect(draft.title_or_default).to eq("Draft")
    end

    it "won't take messages once it's started" do
      expect { new_chat.add_to_draft!("Hi") }.to raise_error(Chat::DraftError, "This chat isn't a draft.")
    end

    it "starts, sending its messages together as my first, and is a chat like any other from then on" do
      draft.add_to_draft!("Lint the pipelines")
      draft.add_to_draft!("Then fix what fails")

      expect { draft.start_draft! }.to have_enqueued_job(ChatReplyJob).with(draft.id)
      expect(draft.reload).to have_attributes(draft: false, status: "generating", last_message_at: be_present)
      expect(draft.messages.sole).to have_attributes(role: "user", content: "Lint the pipelines\n\nThen fix what fails")
      expect(draft.queued_messages).to be_empty
      expect(draft.title).to eq("Lint the pipelines Then fix what fails")
      expect { draft.start_draft! }.to raise_error(Chat::DraftError, "This chat isn't a draft.")
    end

    it "keeps a title given by hand when it starts" do
      draft.add_to_draft!("Lint the pipelines")
      draft.rename!("Pipelines")
      draft.start_draft!
      expect(draft.reload.title).to eq("Pipelines")
    end

    it "starts a new chat with a copy of its messages, its model, effort and Auto, staying as it was" do
      draft.update!(effort: "high", auto_run: true)
      draft.add_to_draft!("Lint the pipelines")
      draft.add_to_draft!("Then fix what fails")

      copy = nil
      expect { copy = draft.start_copy! }.to have_enqueued_job(ChatReplyJob).once
      expect(copy).to have_attributes(draft: false, status: "generating", llm_model: model, effort: "high", auto_run: true, title: "Lint the pipelines Then fix what fails")
      expect(copy.messages.sole.content).to eq("Lint the pipelines\n\nThen fix what fails")
      expect(draft.reload).to have_attributes(draft: true, status: "idle")
      expect(draft.queued_messages.size).to eq(2)
      expect(draft.messages).to be_empty
    end

    it "won't start with no messages, on a model it can't use, or archived" do
      expect { draft.start_draft! }.to raise_error(Chat::DraftError, "Add a message to the draft first.")
      expect { draft.start_copy! }.to raise_error(Chat::DraftError, "Add a message to the draft first.")
      draft.add_to_draft!("Hi")
      model.update!(enabled: false)
      expect { draft.reload.start_draft! }.to raise_error(Chat::DraftError, "Pick another model for this chat first.")
      model.update!(enabled: true)
      draft.archive!
      expect { draft.reload.start_copy! }.to raise_error(Chat::DraftError, "This chat is archived.")
      expect(Chat.count).to eq(1)
    end
  end

  describe "#decide!" do
    let(:chat) { new_chat(status: "waiting") }
    let(:reply) { chat.messages.create!(role: "assistant") }
    let!(:first) { reply.tool_calls.create!(call_id: "call_1", name: "execute_ruby", status: "waiting") }
    let!(:second) { reply.tool_calls.create!(call_id: "call_2", name: "execute_ruby", status: "waiting") }

    it "carries the reply on once nothing else waits on me" do
      expect { chat.decide!(first, "run") }.not_to have_enqueued_job(ChatReplyJob)
      expect(first.reload.decision).to eq("run")
      expect { chat.decide!(second, "reject", "Not that") }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      expect(second.reload).to have_attributes(decision: "reject", reason: "Not that")
      expect(chat.reload.status).to eq("generating")
    end

    it "takes the first answer only" do
      chat.decide!(first, "run")
      expect(chat.decide!(first, "reject")).to be(false)
      expect(first.reload.decision).to eq("run")
    end

    it "takes the first answer only, even from a copy loaded before it" do
      stale = ToolCall.find(second.id)
      chat.decide!(first, "run")
      chat.decide!(second, "run")
      expect { expect(Chat.find(chat.id).decide!(stale, "reject")).to be(false) }.not_to have_enqueued_job(ChatReplyJob)
      expect(second.reload.decision).to eq("run")
    end

    it "starts one reply, however many times it's resumed" do
      chat.decide!(first, "run")
      stale = Chat.find(chat.id)
      expect { chat.decide!(second, "run") }.to have_enqueued_job(ChatReplyJob).exactly(:once)
      expect { stale.resume! }.not_to have_enqueued_job(ChatReplyJob)
    end

    it "starts a RubyLLM chat's reply again, though the one that stopped to wait is still ending" do
      ChatReply.register(ChatReply.new(chat)) do
        chat.decide!(first, "run")
        expect { chat.decide!(second, "run") }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      end
    end

    it "only tells a Claude chat's reply, which waits in its thread, to go on" do
      chat.update!(llm_model: claude_model)
      ChatReply.register(ClaudeReply.new(chat)) do
        expect { chat.decide!(first, "run") }.not_to have_enqueued_job(ChatReplyJob)
        expect(chat.reload.status).to eq("waiting")
        expect { chat.decide!(second, "reject", "Not that") }.not_to have_enqueued_job(ChatReplyJob)
        expect(chat.reload.status).to eq("generating")
      end
      expect(second.reload).to have_attributes(status: "waiting", decision: "reject", reason: "Not that")
    end
  end

  it "stops waiting on an approval when stopped" do
    chat = new_chat(status: "waiting")
    call = chat.messages.create!(role: "assistant").tool_calls.create!(call_id: "c", name: "execute_ruby", status: "waiting")
    chat.stop!
    expect(chat.reload.status).to eq("idle")
    expect(call.reload).to have_attributes(status: "stopped", result: "Stopped before it ran.")
  end

  it "stops a reply whose job never started" do
    chat = new_chat(status: "generating")
    chat.stop!
    expect(chat.reload.status).to eq("interrupted")
  end

  it "archives and unarchives" do
    chat = new_chat
    chat.archive!
    expect(Chat.archived).to eq([chat])
    chat.unarchive!
    expect(Chat.active).to eq([chat])
  end

  describe ".interrupt_unfinished!" do
    it "marks replies that were going, their last message and running scripts, as interrupted" do
      going = new_chat(status: "generating")
      going.messages.create!(role: "user", content: "Hi")
      cut = going.messages.create!(role: "assistant", content: "Half a")
      waiting = new_chat(status: "waiting")
      script = Script.create!(tool: "execute_ruby", status: "running", source: "sleep", host_name: "local", directory: "/tmp", chat_id: going.id)

      Chat.interrupt_unfinished!
      expect(going.reload.status).to eq("interrupted")
      expect(cut.reload).to be_interrupted
      expect(waiting.reload.status).to eq("waiting")
      expect(script.reload).to have_attributes(status: "stopped", note: "overbee restarted while it ran")
    end

    it "interrupts a Claude chat waiting on me, whose reply went with overbee, but not another chat's, which is run again" do
      waiting = new_chat(status: "waiting")
      call = waiting.messages.create!(role: "assistant").tool_calls.create!(call_id: "a", name: "execute_ruby", status: "waiting")
      claude = project.chats.create!(llm_model: claude_model, status: "waiting")
      asked = claude.messages.create!(role: "assistant")
      claude_call = asked.tool_calls.create!(call_id: "toolu_1", name: "execute_ruby", status: "waiting", question: "Run this script?")

      Chat.interrupt_unfinished!
      expect(waiting.reload.status).to eq("waiting")
      expect(call.reload.status).to eq("waiting")
      expect(claude.reload.status).to eq("interrupted")
      expect(claude_call.reload).to have_attributes(status: "stopped", result: "overbee restarted before it was answered.")
      expect(asked.reload).to be_interrupted
      expect(claude.decide!(claude_call, "run")).to be(false)
    end

    it "leaves a reply whose tools had all run whole, and closes those that hadn't" do
      going = new_chat(status: "generating")
      done = going.messages.create!(role: "assistant")
      done.tool_calls.create!(call_id: "a", name: "read_file", status: "done", result: "1: x")
      Chat.interrupt_unfinished!
      expect(done.reload).not_to be_interrupted

      going.reload.update!(status: "generating")
      open = going.messages.create!(role: "assistant")
      call = open.tool_calls.create!(call_id: "b", name: "execute_ruby", status: "running")
      Chat.interrupt_unfinished!
      expect(open.reload).to be_interrupted
      expect(call.reload).to have_attributes(status: "stopped", result: "overbee restarted before it finished.")
    end

    it "says which chats it interrupted" do
      going = new_chat(status: "generating")
      claude = project.chats.create!(llm_model: claude_model, status: "waiting")
      new_chat(status: "waiting")
      new_chat(status: "interrupted")
      expect(Chat.interrupt_unfinished!).to contain_exactly(going.id, claude.id)
    end
  end

  describe ".resume_after_restart!" do
    include ActiveJob::TestHelper

    it "carries on the replies the restart cut short, with a note saying so, and only those" do
      going = new_chat(status: "generating")
      going.messages.create!(role: "user", content: "Deploy it")
      going.messages.create!(role: "assistant", content: "Deploying")
      earlier = new_chat(status: "interrupted")
      ids = Chat.interrupt_unfinished!

      expect { Chat.resume_after_restart!(ids) }.to have_enqueued_job(ChatReplyJob).exactly(:once).with(going.id)
      expect(going.reload).to have_attributes(status: "generating", resumed_after_restart_at: be_within(1.second).of(Time.current))
      expect(going.messages.last).to have_attributes(role: "user", content: Chat::RESTART_NOTE)
      expect(earlier.reload.status).to eq("interrupted")
    end

    it "leaves one carried on within the window interrupted, logging why, but carries it on after" do
      chat = new_chat(status: "interrupted", resumed_after_restart_at: 19.minutes.ago)
      allow(Rails.logger).to receive(:error)
      expect { Chat.resume_after_restart!([chat.id]) }.not_to have_enqueued_job(ChatReplyJob)
      expect(chat.reload.status).to eq("interrupted")
      expect(Rails.logger).to have_received(:error).with(/chat #{chat.id} .*cut short by a restart again.*left interrupted/)

      chat.update!(resumed_after_restart_at: 21.minutes.ago)
      expect { Chat.resume_after_restart!([chat.id]) }.to have_enqueued_job(ChatReplyJob).with(chat.id)
    end

    it "leaves a chat that's been stopped since, as it's no longer interrupted" do
      chat = new_chat(status: "idle")
      expect { Chat.resume_after_restart!([chat.id]) }.not_to have_enqueued_job(ChatReplyJob)
    end

    it "leaves an archived chat, or one whose model's gone, as it is" do
      archived = new_chat(status: "interrupted", archived_at: Time.current)
      modelless = project.chats.create!(status: "interrupted")
      expect { Chat.resume_after_restart!([archived.id, modelless.id]) }.not_to have_enqueued_job(ChatReplyJob)
      expect([archived.reload.status, modelless.reload.status]).to eq(%w[interrupted interrupted])
    end
  end

  describe "wake tokens" do
    it "find their chat, for minutes" do
      chat = new_chat
      token = chat.generate_token_for(:wake)
      expect(Chat.find_by_token_for(:wake, token)).to eq(chat)
      travel 11.minutes do
        expect(Chat.find_by_token_for(:wake, token)).to be_nil
      end
      expect(Chat.find_by_token_for(:wake, "nonsense")).to be_nil
    end
  end

  describe "its entry in the sidebar" do
    let(:stream) { "#{project.to_gid_param}:chats" }

    it "moves to the top of the active chats when it has a message, and is replaced as its state changes" do
      chat = new_chat
      expect { chat.ask!("Hi") }.to have_broadcasted_to(stream)
        .with(a_string_including(%(action="prepend" target="active_chats_project_#{project.id}"), %(id="item_chat_#{chat.id}"), "Hi"))
      expect { chat.update!(status: "waiting") }.to have_broadcasted_to(stream)
        .with(a_string_including(%(action="replace" target="item_chat_#{chat.id}"), %(data-status="waiting")))
      expect { chat.update!(auto_run: true) }.not_to have_broadcasted_to(stream)
    end

    it "leaves the active chats when archived, and comes back when unarchived" do
      chat = new_chat(title: "Hi")
      expect { chat.archive! }.to have_broadcasted_to(stream)
        .with(a_string_including(%(action="remove" target="item_chat_#{chat.id}")))
      expect { chat.unarchive! }.to have_broadcasted_to(stream)
        .with(a_string_including(%(action="prepend")))
    end

    it "keeps the title a job wrote meanwhile, when another copy of the chat changes" do
      chat = new_chat(title: "Hi", status: "generating")
      Chat.find(chat.id).update!(title: "🧹 Fix the pipeline")
      expect { chat.update!(status: "idle") }.to have_broadcasted_to(stream)
        .with(a_string_including(%(id="item_chat_#{chat.id}"), "🧹 Fix the pipeline"))
      expect { chat.update!(last_message_at: Time.current) }.to have_broadcasted_to(stream)
        .with(a_string_including(%(action="prepend"), "🧹 Fix the pipeline"))
    end
  end

  describe "#active_since" do
    it "is when it got busy, kept while it's generating or waiting on me, and cleared after" do
      chat = new_chat
      expect(chat.active_since).to be_nil

      started = Time.current.change(usec: 0)
      travel_to(started) { chat.ask!("Hi") }
      expect(chat.reload.active_since).to eq(started)

      travel(5.minutes) do
        chat.update!(status: "waiting", last_message_at: Time.current)
        chat.update!(status: "generating")
      end
      expect(chat.reload.active_since).to eq(started)

      chat.update!(status: "idle")
      expect(chat.reload.active_since).to be_nil
    end

    it "puts it back where it goes in the sidebar as it gets busy" do
      chat = new_chat(title: "Hi")
      started = Time.current.change(usec: 0)
      expect { travel_to(started) { chat.update!(status: "generating") } }.to have_broadcasted_to("#{project.to_gid_param}:chats")
        .with(a_string_including(%(action="prepend"), %(data-active-since="#{started.to_i * 1000}")))
    end
  end

  it "orders the sidebar with busy chats first, the one that started last on top, then the rest by their last message" do
    older_busy = new_chat(title: "older busy")
    newer_busy = new_chat(title: "newer busy")
    new_chat(title: "idle", last_message_at: 1.minute.ago)
    new_chat(title: "stale", last_message_at: 1.day.ago)
    travel_to(10.minutes.ago) { older_busy.update!(status: "generating") }
    travel_to(5.minutes.ago) { newer_busy.update!(status: "waiting") }
    older_busy.update!(last_message_at: Time.current)

    expect(project.chats.sidebar_order.map(&:title)).to eq(["newer busy", "older busy", "idle", "stale"])
  end

  it "says which projects have a chat working, or waiting on me, which wins" do
    other = hosts(:local).projects.create!(key: "other", directory: "/src/other")
    new_chat(status: "generating")
    new_chat(status: "waiting")
    other.chats.create!(status: "generating")
    other.chats.create!(status: "idle")
    expect(Chat.busy_by_project([project.id, other.id])).to eq(project.id => "waiting", other.id => "generating")
  end

  describe "titles and slugs" do
    let(:summarizer) { server.llm_models.create!(model_id: "gemma4:12b", summarizer_model: true) }

    def titled(title = "Lint the pipelines")
      new_chat.tap { it.ask!(title) }.reload
    end

    it "has the summarizer write its title after my first message, and only then, if there's a summarizer" do
      expect { new_chat.ask!("Hi") }.not_to have_enqueued_job(ChatTitleJob)
      summarizer
      chat = new_chat
      expect { chat.ask!("Hi") }.to have_enqueued_job(ChatTitleJob).with(chat.id)
      expect { chat.ask!("Again") }.not_to have_enqueued_job(ChatTitleJob)
    end

    it "takes the summarizer's title and a slug from it, the old slug still finding the chat" do
      chat = titled
      allow(ChatTitle).to receive(:generate).with(chat).and_return("🧹 Fix the pipeline's lint")
      expect { chat.retitle! }.to have_broadcasted_to(chat.to_gid_param).with(a_string_including(%(target="names_chat_#{chat.id}"), "🧹 Fix the pipeline"))
      expect(chat.reload).to have_attributes(title: "🧹 Fix the pipeline's lint", slug: "fix-the-pipelines-lint", title_custom: false, slug_custom: false)
      expect(Chat.find_by_slug("lint-the-pipelines")).to eq(chat)
      expect(Chat.find_by_slug("fix-the-pipelines-lint")).to eq(chat)
      expect(Chat.find_by_slug("nope")).to be_nil
    end

    it "cuts my first message again with no summarizer" do
      chat = titled
      chat.update!(title: "Something else")
      chat.retitle!
      expect(chat.reload.title).to eq("Lint the pipelines")
    end

    it "keeps a title or slug given by hand, writing only the other" do
      chat = titled
      allow(ChatTitle).to receive(:generate).and_return("🧹 Fix the lint")
      chat.rename!("  My   pipeline  ")
      expect(chat.reload).to have_attributes(title: "My pipeline", title_custom: true, slug: "my-pipeline", slug_custom: false)
      chat.retitle!
      expect(chat.reload).to have_attributes(title: "My pipeline", slug: "fix-the-lint")

      expect(chat.reslug!("Pipes!")).to be(true)
      expect(chat.reload).to have_attributes(slug: "pipes", slug_custom: true)
      chat.retitle!
      expect(chat.reload).to have_attributes(title: "My pipeline", slug: "pipes")
      expect(Chat.find_by_slug("fix-the-lint")).to eq(chat)
    end

    it "writes a title or slug cleared by hand again" do
      chat = titled
      chat.rename!("Mine")
      chat.reslug!("mine")
      expect { chat.rename!(" ") }.to have_enqueued_job(ChatTitleJob).with(chat.id)
      expect(chat.reload).to have_attributes(title: "Mine", title_custom: false)
      chat.reslug!("")
      expect(chat.reload).to have_attributes(slug: "mine", slug_custom: false)
    end

    it "won't take another chat's slug by hand, but takes one it had, dropping it as an alias" do
      other = titled("Other things")
      other.update!(slug: "other-renamed")
      chat = titled
      expect(chat.reslug!("other-renamed")).to be(false)
      expect(chat.errors[:slug]).to eq(["is taken"])
      expect(chat.reload.reslug!("other-things")).to be(true)
      expect(Chat.find_by_slug("other-things")).to eq(chat)
      expect(ChatSlugAlias.where(slug: "other-things")).to be_empty
    end

    it "makes no slug another chat had" do
      titled.update!(slug: "renamed")
      expect(titled.slug).to eq("lint-the-pipelines-2")
    end

    it "gets one from its title with its first message, which a title changed otherwise doesn't change" do
      chat = new_chat
      expect(chat.slug).to be_nil
      chat.ask!("Lint the pipeline's errors")
      expect(chat.reload.slug).to eq("lint-the-pipelines-errors")
      chat.update!(title: "Something else")
      expect(chat.reload.slug).to eq("lint-the-pipelines-errors")
    end

    it "takes the title written with a compaction's summary, without it" do
      chat = titled
      compaction = chat.messages.create!(role: "compaction", content: "## Summary\n\nLints.\n\n<title>📋 Pipeline lint summary</title>\n")
      chat.compacted!(compaction)
      expect(compaction.reload.content).to eq("## Summary\n\nLints.")
      expect(chat.reload).to have_attributes(title: "📋 Pipeline lint summary", slug: "pipeline-lint-summary")

      other = chat.messages.create!(role: "compaction", content: "No title")
      chat.compacted!(other)
      expect(other.reload.content).to eq("No title")
      expect(chat.reload.title).to eq("📋 Pipeline lint summary")
    end

    it "numbers one already taken, archived chats' included, and names one with no words by its id" do
      new_chat.tap { it.ask!("Lint the pipelines") }.archive!
      expect(new_chat.tap { it.ask!("Lint the pipelines") }.reload.slug).to eq("lint-the-pipelines-2")
      chat = new_chat.tap { it.ask!("🎉") }
      expect(chat.reload.slug).to eq("chat-#{chat.id}")
    end
  end
end
