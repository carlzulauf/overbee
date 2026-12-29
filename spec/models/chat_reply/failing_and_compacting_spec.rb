require "rails_helper"
require "support/chat_reply_context"

# A chat's reply failing, and compacting (see spec/support/chat_reply_context.rb)
RSpec.describe ChatReply do
  include_context "a chat reply"

  describe "failing" do
    it "says why the model couldn't be asked" do
      stub_replies RubyLLM::ServerError.new("The server fell over")
      ask("Hi")
      expect(chat).to have_attributes(status: "failed", error: include("fell over"))
    end

    it "needs a model that can be used" do
      model.update!(enabled: false)
      ask("Hi")
      expect(chat).to have_attributes(status: "failed", error: include("qwen3:30b", "Pick another"))
    end

    it "stops a model that keeps making bad calls" do
      chat.update!(auto_run: true)
      stub_replies tool_call(:no_such_tool)
      ask("Go")
      expect(chat).to have_attributes(status: "failed", error: include("3 bad tool calls"))
      expect(chat.tool_calls.count).to eq(3)
    end

    it "lets a model run as many rounds of tools as it likes" do
      chat.update!(auto_run: true)
      stub_replies(*Array.new(30) { tool_call(:execute_ruby, code: "puts 1") }, "Done.")
      ask("Go")
      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.map(&:status)).to eq(%w[done] * 30)
      expect(chat.messages.last.content).to eq("Done.")
    end
  end

  describe "compacting" do
    let(:llms) { [] }

    before do
      allow(ChatReply).to receive(:client).and_wrap_original { |original, *args| original.call(*args).tap { llms << it } }
    end

    def compact(instructions = nil)
      chat.compact!(instructions)
      reply
    end

    def compaction = chat.messages.where(role: "compaction").last

    def sent(llm = llms.last) = llm.messages.map { [it.role, it.content.to_s] }

    it "asks the model for a summary, without tools, into the compaction, and compacts what came before it" do
      stub_replies "Hello.", "## Summary\nWe said hello."
      ask("Hi")
      compact("Keep the greeting")

      expect(chat).to have_attributes(status: "idle", error: nil, activated_skills: [])
      expect(compaction).to have_attributes(content: "## Summary\nWe said hello.", llm_model_name: "qwen3:30b",
        instructions: "Keep the greeting", compacted: false, interrupted: false, output_tokens: 1)
      expect(chat.messages.where(compacted: true).map(&:role)).to eq(%w[user assistant])
      expect(llms.last.tools).to be_empty
      expect(sent.drop(1)).to eq([[:user, "Hi"], [:assistant, "Hello."], [:user, Compaction.prompt("Keep the greeting")],
        [:assistant, "## Summary\nWe said hello."]])
      expect(Compaction.prompt("Keep the greeting")).to include("Don't call any tools", "Keep the greeting")
      # The figures shown are the next reply's
      expect(chat.last_reply).to be_nil
    end

    it "gives the model the summary, and what's said after it, from then on" do
      stub_replies "Hello.", "We said hello.", "Hello again."
      ask("Hi")
      compact
      ask("Again")

      expect(sent.drop(1)).to eq([[:user, Compaction.context("We said hello.")], [:user, "Again"], [:assistant, "Hello again."]])
      expect(Compaction.context("We said hello.")).to include("<compacted_context>\nWe said hello.\n</compacted_context>")
      expect(llms.last.tools).not_to be_empty
    end

    it "summarizes the last summary, and what's come since, when it's compacted again" do
      stub_replies "Hello.", "We said hello.", "Hello again.", "We said hello twice."
      ask("Hi")
      compact
      ask("Again")
      compact

      expect(sent.drop(1).first(3).map(&:second)).to eq([Compaction.context("We said hello."), "Again", "Hello again."])
      expect(chat.messages.in_context.map(&:content)).to eq(["We said hello twice."])
    end

    it "is started by /compact, with what follows it as its instructions" do
      stub_replies "Hello.", "Summary."
      ask("Hi")
      ask("/compact  keep it short ")
      expect(chat.messages.where(role: "user").count).to eq(1)
      expect(compaction).to have_attributes(content: "Summary.", instructions: "keep it short")
    end

    it "fails without compacting anything when the model writes no summary" do
      stub_replies "Hello.", ""
      ask("Hi")
      compact

      expect(chat).to have_attributes(status: "failed", error: include("didn't write a summary"))
      expect(compaction).to have_attributes(interrupted: true, compacted: true)
      expect(chat.messages.in_context.map(&:role)).to eq(%w[user assistant])
    end

    it "leaves the conversation as it was when the model fails, and it goes on without the compaction" do
      stub_replies "Hello.", RubyLLM::ServerError.new("The server fell over"), "Hello again."
      ask("Hi")
      compact
      expect(chat).to have_attributes(status: "failed", error: include("fell over"))
      expect(compaction).to have_attributes(interrupted: true, compacted: true)

      ask("Again")
      expect(sent.drop(1).map(&:first)).to eq(%i[user assistant user assistant])
    end

    describe "by itself, before my message" do
      let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true, context_length: 32768, auto_compact_at: 1_000) }

      it "queues my message, compacts the chat, and then sends my message, whole, after the summary" do
        stub_replies "Hello.", "## Summary\nWe said hello.", "Got it."
        ask("Hi")
        long = "x" * 3_000
        expect(chat.ask!(long)).to have_attributes(role: "compaction", trigger: "before_message", trigger_tokens: 1_002)
        expect(chat.queued_messages.map(&:content)).to eq([long])
        reply
        expect(chat.messages.in_context.map(&:role)).to eq(%w[compaction])
        expect(chat.compaction_due?(adding: long)).to be(false)

        chat.send_queued!
        reply
        expect(chat.queued_messages).to be_empty
        expect(chat.messages.in_context.map { [it.role, it.content] }).to eq([["compaction", "## Summary\nWe said hello."], ["user", long], ["assistant", "Got it."]])
        expect(sent.drop(1).first(2)).to eq([[:user, Compaction.context("## Summary\nWe said hello.")], [:user, long]])
      end

      it "sends my message as it is when the chat's switched off, or isn't due" do
        stub_replies "Hello.", "Again."
        ask("Hi")
        chat.update!(auto_compact: false)
        expect(chat.ask!("x" * 3_000)).to have_attributes(role: "user")
        reply
        chat.update!(auto_compact: true)
        # the last reply counted what it was given
        expect(chat.reload.ask!("Short")).to have_attributes(role: "user")
      end

      it "compacts before sending what's queued when that's what makes it due" do
        stub_replies "Hello.", "Summary.", "Got it."
        ask("Hi")
        chat.queued_messages.create!(content: "y" * 3_000)
        chat.send_queued!
        expect(chat.messages.last).to have_attributes(role: "compaction", trigger: "before_message")
        reply
        chat.send_queued!
        expect(chat.messages.last).to have_attributes(role: "user", content: "y" * 3_000)
      end
    end

    describe "by itself, between tool calls" do
      let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true, context_length: 32768, auto_compact_at: 1_000) }

      before { chat.update!(auto_run: true) }

      it "stops once a round's results take the next request over the threshold, compacts, and carries on" do
        stub_replies tool_call(:execute_ruby, code: "puts 'x' * 4_000"), "## Summary\nPrinted x's.", "Done."
        ask("Print lots of x's")

        expect(chat.tool_calls.sole).to have_attributes(status: "done", result: include("x" * 4_000))
        expect(compaction).to have_attributes(trigger: "mid_reply", trigger_tokens: be > 1_000)
        expect(chat.status).to eq("generating")

        reply
        expect(compaction.content).to eq("## Summary\nPrinted x's.")
        expect(chat.messages.last).to have_attributes(role: "user", content: include("as it neared the model's context", "Print lots of x's"))
        reply
        expect(chat).to have_attributes(status: "idle", error: nil)
        expect(chat.messages.in_context.map(&:role)).to eq(%w[compaction user assistant])
        expect(last_reply.content).to eq("Done.")
      end

      it "goes on as it was when the chat's switched off" do
        chat.update!(auto_compact: false)
        stub_replies tool_call(:execute_ruby, code: "puts 'x' * 4_000"), "Printed."
        ask("Print lots of x's")

        expect(chat).to have_attributes(status: "idle", error: nil)
        expect(last_reply.content).to eq("Printed.")
        expect(compaction).to be_nil
      end
    end

    describe "when the context overflows" do
      # Ollama's answer to a prompt over num_ctx, from /v1/chat/completions
      def overflow_from_ollama
        stub_request(:post, "http://frix:11434/v1/chat/completions").to_return(status: 400, headers: {"Content-Type" => "application/json"},
          body: {error: {message: "the prompt is longer than the context length currently available to the model; " \
            "reduce the prompt or increase the context length", type: "invalid_request_error", param: nil, code: nil}}.to_json)
      end

      before do
        stub_replies "Hello."
        ask("Hi")
        # the model's asked for real from here, of WebMock's stubs
        RubyLLM::TestHelper::Script.clear
      end

      it "compacts the chat, and carries on once the summary's written" do
        overflow_from_ollama
        chat.ask!("Read it all")
        reply

        expect(chat.status).to eq("generating")
        expect(compaction).to have_attributes(trigger: "overflow", content: "")
        expect(chat.messages.where(role: "user").last.content).to eq("Read it all")

        stub_replies "## Summary\nWe said hello.", "Carrying on."
        reply
        expect(chat.messages.last).to have_attributes(role: "user", content: include("as it outgrew the model's context", "<my_last_message>\nRead it all\n"))
        reply
        expect(chat).to have_attributes(status: "idle", error: nil)
        expect(chat.messages.in_context.map(&:role)).to eq(%w[compaction user assistant])
      end

      it "fails, saying how to go on, when the chat doesn't compact by itself" do
        chat.update!(auto_compact: false)
        overflow_from_ollama
        chat.ask!("Read it all")
        reply

        expect(chat).to have_attributes(status: "failed",
          error: "The chat's too long for qwen3:30b. Compact it (⋮ or /compact), or turn on auto-compaction.")
        expect(chat.messages.where(role: "compaction")).to be_empty
      end

      # Ollama's stream for a prompt over num_ctx whose oldest messages it
      # dropped, so it counted only the system prompt and the last one
      def truncated_by_ollama
        chunks = [
          {choices: [{index: 0, delta: {role: "assistant", content: "UNKNOWN."}, finish_reason: nil}]},
          {choices: [{index: 0, delta: {}, finish_reason: "stop"}]},
          {choices: [], usage: {prompt_tokens: 44, completion_tokens: 2, total_tokens: 46}}
        ]
        body = chunks.map { "data: #{it.merge(id: "chatcmpl-1", object: "chat.completion.chunk", model: "qwen3:30b").to_json}\n\n" }.join + "data: [DONE]\n\n"
        stub_request(:post, "http://frix:11434/v1/chat/completions").to_return(status: 200, headers: {"Content-Type" => "text/event-stream"}, body: body)
      end

      it "takes a reply that Ollama made from part of the conversation as an overflow, keeping nothing of it" do
        model.update!(context_length: 8_192)
        chat.messages.create!(role: "user", content: "x" * 30_000)
        chat.update!(status: "generating")
        truncated_by_ollama
        reply

        expect(chat.status).to eq("generating")
        expect(compaction).to have_attributes(trigger: "overflow")
        expect(chat.messages.where(role: "assistant").map(&:content)).to eq(["Hello."])
      end

      it "keeps a reply whose prompt Ollama counted fewer tokens of than estimated, when it fits" do
        chat.messages.create!(role: "user", content: "x" * 3_000)
        chat.update!(status: "generating")
        truncated_by_ollama
        reply

        expect(chat.status).to eq("idle")
        expect(last_reply.content).to eq("UNKNOWN.")
      end
    end

    describe "a conversation too big for the model whole" do
      # Each message's own words, which the records cut to 8,000 characters
      # at each end
      def said(count, size)
        count.times do |n|
          chat.messages.create!(role: n.even? ? "user" : "assistant", content: "#{n}:" + "word " * (size / 5))
        end
      end

      it "is written from the records, in a fresh conversation without tools" do
        said(4, 20_000)
        stub_replies "## Summary\nFrom the records."
        compact

        expect(chat.status).to eq("idle")
        expect(compaction.content).to eq("## Summary\nFrom the records.")
        expect(llms.last.tools).to be_empty
        expect(sent.drop(1).size).to eq(2)
        expect(sent.drop(1).first.second).to start_with("The conversation so far, carried over from another model or session:\n\n<previous_conversation>\n")
          .and include("characters cut").and end_with(Compaction.prompt)
      end

      it "falls back to the records when the whole conversation overflows the model" do
        said(2, 100)
        stub_replies RubyLLM::ContextLengthExceededError.new("the prompt is longer than the context length"), "From the records."
        compact

        expect(chat.status).to eq("idle")
        expect(compaction.content).to eq("From the records.")
        expect(llms.size).to eq(2)
        expect(sent.drop(1).first.second).to include("<previous_conversation>")
      end

      it "is written in pieces when even the records don't fit, each with the summary so far, the last one's title kept" do
        model.update!(context_length: 8_192)
        said(4, 12_000)
        stub_replies "First.\n<title>🧪 Not this one</title>", "Second.", "Third.", "Fourth.\n<title>🧪 The whole thing</title>"
        compact

        expect(chat).to have_attributes(status: "idle", title: "🧪 The whole thing")
        expect(compaction.content).to eq("Fourth.")
        # the reply's own client, then one for each piece
        expect(llms.size).to eq(5)
        expect(sent(llms[1]).drop(1).first.second).to start_with("The conversation so far").and end_with(Compaction.prompt)
        expect(sent(llms[2]).drop(1).first.second).to start_with(Compaction.context("First."))
          .and include("The conversation that came after that summary:\n\n<conversation_continued>\n<message role=\"assistant\">\n1:")
        expect(sent(llms[4]).drop(1).first.second).to start_with(Compaction.context("Third."))
      end

      it "fails, compacting nothing, when a piece still overflows at an eighth of the size" do
        model.update!(context_length: 8_192)
        said(2, 12_000)
        stub_replies(*Array.new(4) { RubyLLM::ContextLengthExceededError.new("too long") })
        compact

        expect(chat).to have_attributes(status: "failed", error: "too long")
        expect(compaction).to have_attributes(interrupted: true, compacted: true)
      end
    end

    it "is marked stopped when it's interrupted" do
      stub_replies "Hello."
      ask("Hi")
      chat.compact!
      chat.interrupt!("Stopped.")
      expect(compaction).to have_attributes(interrupted: true, compacted: true)
      expect(chat.messages.in_context.count).to eq(2)
    end
  end
end
