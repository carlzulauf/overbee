require "rails_helper"
require "support/claude_reply_context"

# A Claude reply's sessions, and compacting them (see spec/support/claude_reply_context.rb)
RSpec.describe ClaudeReply do
  include_context "a Claude reply"

  describe "sessions" do
    let(:session_id) { "00000000-0000-4000-8000-000000000002" }

    it "keeps the session claude was in, with its account and the last message it's seen" do
      ask("What's Ruby's version?", :tool_call)

      expect(chat).to have_attributes(claude_session_id: session_id, claude_model_server: server, claude_session_message_id: replies.last.id)
      expect(File.exist?(session_file)).to be(true)
      expect(resumed).to be_nil
    end

    it "resumes it on the same account, with the chat's model now, and gives it my message alone" do
      ask("What's Ruby's version?", :tool_call)
      chat.update!(llm_model: claude_model(server, model_id: "claude-opus-5-5"))
      ask("Which model are you, and what did the tool say?", :resume_other_model)

      expect(chat).to have_attributes(status: "idle", claude_session_id: session_id, claude_session_message_id: replies.last.id)
      expect(resumed).to eq(session_id)
      expect(model_flag).to eq("claude-opus-5-5")
      expect(sent).to eq("Which model are you, and what did the tool say?")
      expect(replies.last).to have_attributes(llm_model_name: "claude-opus-5-5", content: start_with("I'm Claude Opus 5.5"))
      expect(File.readlines(session_file).size).to eq(2)
    end

    it "keeps what each reply would have cost on the API, from the session's total, on its last message" do
      ask("What's Ruby's version?", :tool_call)
      expect(replies.map(&:api_cost_usd)).to eq([nil, 0.0040228])
      chat.update!(llm_model: claude_model(server, model_id: "claude-opus-5-5"))
      ask("Which model are you, and what did the tool say?", :resume_other_model)

      expect(replies.last.api_cost_usd).to be_within(1e-9).of(0.014044)
      expect(chat.claude_session_cost_usd).to eq(0.0180668)
    end

    it "starts a new session on another account, with the conversation so far, a long result cut to its ends" do
      ask("What's Ruby's version?", :tool_call)
      asking, answer = replies
      call = asking.tool_calls.sole
      call.update!(result: "#{"a" * 1500}#{"b" * 3000}#{"c" * 1500}")
      work_dir = claude_config_dir
      work = claude_server(work_dir)
      chat.update!(llm_model: claude_model(work))
      claude_replies(work_dir, :plain)
      chat.ask!("And the capital of France?")
      reply

      expect(chat).to have_attributes(status: "idle", claude_session_id: "00000000-0000-4000-8000-000000000001", claude_model_server: work)
      run = claude_runs(work_dir).sole
      expect(resumed(run)).to be_nil
      expect(sent(run)).to eq(<<~TEXT.chomp)
        The conversation so far, carried over from another model or session:

        <previous_conversation>
        <message role="user">
        What's Ruby's version?
        </message>

        <message role="assistant">
        <tool_call name="mcp__rbbot__execute_ruby">
        <arguments>{"code":"puts RUBY_VERSION"}</arguments>
        <result>
        #{"a" * 1500}#{"b" * 500}
        [… 2000 characters cut …]
        #{"b" * 500}#{"c" * 1500}
        </result>
        </tool_call>
        </message>

        <message role="assistant">
        #{answer.content}
        </message>
        </previous_conversation>

        And the capital of France?
      TEXT
    end

    it "starts a new session, with the conversation so far, when the session's file is gone" do
      ask("What's Ruby's version?", :tool_call)
      File.delete(session_file)
      ask("And the capital of France?", :plain)

      expect(chat).to have_attributes(status: "idle", claude_session_id: "00000000-0000-4000-8000-000000000001")
      expect(resumed).to be_nil
      expect(sent).to start_with("The conversation so far, carried over from another model or session:\n\n<previous_conversation>\n")
        .and end_with("</previous_conversation>\n\nAnd the capital of France?")
    end

    it "is forgotten, with the chat kept, when its server's deleted" do
      ask("What's Ruby's version?", :tool_call)
      server.destroy!
      expect(chat.reload).to have_attributes(claude_session_id: session_id, claude_model_server_id: nil, llm_model: nil)
      expect(chat.messages.count).to eq(3)
    end

    it "starts a new session when claude can't find the one it's resuming, though its file is there" do
      ask("What's Ruby's version?", :tool_call)
      ask("And the capital of France?", :plain, lose_session: true)

      expect(chat).to have_attributes(status: "idle", error: nil, claude_session_id: "00000000-0000-4000-8000-000000000001")
      lost, fresh = claude_runs.last(2)
      expect(resumed(lost)).to eq(session_id)
      expect(sent(lost)).to eq("And the capital of France?")
      expect(resumed(fresh)).to be_nil
      expect(sent(fresh)).to include("<previous_conversation>", "puts RUBY_VERSION").and end_with("And the capital of France?")
      expect(replies.last.content).to eq("Paris.")
      expect([replies.last.api_cost_usd, chat.claude_session_cost_usd]).to eq([0.005448, 0.005448])
    end

    it "is left for RubyLLM to rebuild from the records on another server's model, and told what it missed when the chat's back" do
      ask("What's Ruby's version?", :tool_call)
      openrouter = ModelServer.new(name: "OpenRouter", base_url: "https://openrouter.ai/api/v1", kind: "openrouter", api_key: "or-key")
        .tap { |openrouter| openrouter.save!(validate: false) }
      chat.update!(llm_model: openrouter.llm_models.create!(model_id: "deepseek/deepseek-v3.2", enabled: true))
      chunks = [{role: "assistant", content: "Still 4.0.9."}, {}].each_with_index.map do |delta, index|
        {id: "gen-1", model: "deepseek/deepseek-v3.2", choices: [{index: 0, delta: delta, finish_reason: ("stop" if index == 1)}],
         usage: ({prompt_tokens: 50, completion_tokens: 5} if index == 1)}.compact
      end
      body = nil
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions")
        .with { |request| body = JSON.parse(request.body) }
        .to_return(status: 200, headers: {"Content-Type" => "text/event-stream"}, body: chunks.map { |chunk| "data: #{chunk.to_json}\n\n" }.join + "data: [DONE]\n\n")
      chat.ask!("And on OpenRouter?")
      ChatReply.new(chat.reload).run

      expect(chat.reload).to have_attributes(status: "idle", error: nil)
      expect(replies.last).to have_attributes(content: "Still 4.0.9.", llm_model_name: "deepseek/deepseek-v3.2")
      messages = body["messages"]
      expect(messages.map { |message| message["role"] }).to eq(%w[developer user assistant tool assistant user])
      call = chat.tool_calls.sole
      expect(messages[2]["tool_calls"]).to eq([{"id" => call.call_id, "type" => "function",
                                                "function" => {"name" => "execute_ruby", "arguments" => %({"code":"puts RUBY_VERSION"})}}])
      expect(messages[3]).to include("tool_call_id" => call.call_id, "content" => call.result)
      expect(messages[4]["content"]).to eq("Ruby version is 4.0.9.")

      chat.update!(llm_model: model)
      ask("And back on Claude?", :resume_other_model)
      expect(chat.status).to eq("idle")
      expect(resumed).to eq(session_id)
      expect(sent).to eq(<<~TEXT.chomp)
        The conversation since you last replied in this session, carried over from another model:

        <conversation_since>
        <message role="user">
        And on OpenRouter?
        </message>

        <message role="assistant">
        Still 4.0.9.
        </message>
        </conversation_since>

        And back on Claude?
      TEXT
      expect(chat.claude_session_message_id).to eq(replies.last.id)
    end
  end

  describe "compacting" do
    let(:session_id) { "00000000-0000-4000-8000-000000000002" }

    def compact(stream, instructions = nil, **options)
      claude_replies(config_dir, stream, **options)
      chat.compact!(instructions)
      reply
    end

    def compaction = chat.messages.where(role: "compaction").last

    it "only logs a compaction of Claude Code's own, which is switched off, and goes on as if it hadn't happened" do
      warnings = []
      allow(Rails.logger).to receive(:warn).and_wrap_original do |original, message|
        warnings << message
        original.call(message)
      end
      ask("What's Ruby's version?", :compact_boundary)

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(replies.map(&:content)).to eq(["", "Ruby version is 4.0.9."])
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: include("stdout"))
      expect(chat.messages.where(role: "compaction")).to be_empty
      expect(warnings.grep(/compacted its session in spite of DISABLE_AUTO_COMPACT/).size).to eq(2)
      expect(warnings.last).to include("compact_boundary", '"pre_tokens":367392')
    end

    it "asks the session it resumes for the summary, and leaves it once it's written" do
      ask("What's Ruby's version?", :tool_call)
      compact(:resume_other_model, "Mention the version")

      expect(chat).to have_attributes(status: "idle", error: nil, claude_session_id: nil, claude_model_server_id: nil,
        claude_session_message_id: nil, claude_session_cost_usd: nil)
      expect(resumed).to eq(session_id)
      expect(sent).to eq(Compaction.prompt("Mention the version"))
      expect(compaction).to have_attributes(content: start_with("I'm Claude Opus 5.5"), compacted: false, interrupted: false)
      expect(chat.messages.where(compacted: true).map(&:role)).to eq(%w[user assistant assistant])
      expect(replies.size).to eq(2)
    end

    it "refuses the model's tool calls, and records none" do
      ask("What's the capital of France?", :plain)
      compact(:tool_call)

      expect(chat.status).to eq("idle")
      expect(claude_tool_results(config_dir).sole["content"]).to include("being compacted")
      expect(chat.tool_calls).to be_empty
      expect(chat.scripts).to be_empty
      expect(compaction.content).to eq("Ruby version is 4.0.9.")
    end

    it "starts a new session for the next reply, given the summary as the conversation" do
      ask("What's Ruby's version?", :tool_call)
      compact(:resume_other_model)
      ask("And the capital of France?", :plain)

      expect(resumed).to be_nil
      expect(sent).to eq(<<~TEXT.chomp)
        The conversation so far, carried over from another model or session:

        <previous_conversation>
        #{Compaction.context(compaction.content)}
        </previous_conversation>

        And the capital of France?
      TEXT
      expect(chat.claude_session_id).to eq("00000000-0000-4000-8000-000000000001")
    end

    it "writes from the records, in a new session, when the session's too long for the model, and doesn't record claude's complaint" do
      ask("What's the capital of France?", :plain)
      compact(:plain, streams: %w[plain blocking_limit plain])

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(claude_runs.size).to eq(3)
      expect(resumed(claude_runs[1])).to eq("00000000-0000-4000-8000-000000000001")
      expect(resumed).to be_nil
      expect(sent).to start_with("The conversation so far, carried over from another model or session:\n\n<previous_conversation>\n")
        .and end_with("</previous_conversation>\n\n#{Compaction.prompt}")
      expect(compaction.content).to eq("Paris.")
      expect(chat.messages.pluck(:content)).not_to include("Prompt is too long")
    end

    it "writes in pieces, each asked on its own, when even the records are too long for the model" do
      model.update!(context_length_override: 8_192)
      ask("What's the capital of France?", :plain)
      chat.messages.create!(role: "user", content: "x " * 10_000)
      chat.messages.create!(role: "assistant", content: "y " * 10_000)
      compact(:plain, answers: ["too_long", "First.", "Second.", "Third.\n<title>🧪 In pieces</title>"])

      expect(chat).to have_attributes(status: "idle", error: nil, title: "🧪 In pieces")
      expect(compaction.content).to eq("Third.")
      expect(claude_runs.count { it["argv"].include?("stream-json") }).to eq(1)
      asks = claude_calls(config_dir).select { |call| call["argv"].first(3) == ["-p", "--output-format", "json"] }
      expect(asks.size).to eq(4)
      expect(asks.last["stdin"]).to start_with(Compaction.context("Second.")).and end_with(Compaction.prompt)
    end

    it "is written by the Claude model that wrote the last reply when the chat's moved to a model it's too long for" do
      ask("What's the capital of France?", :plain)
      ollama = ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) }
      small = ollama.llm_models.create!(model_id: "qwen3:30b", enabled: true, context_length: 4_096)
      replies.last.update!(context_tokens: 50_000)
      chat.update!(llm_model: small)
      claude_replies(config_dir, :resume_other_model)
      chat.compact!
      perform_enqueued_jobs(only: ChatReplyJob)

      expect(chat.reload).to have_attributes(status: "idle", error: nil, llm_model: small)
      expect(compaction).to have_attributes(summarizer_model: model, content: start_with("I'm Claude Opus 5.5"))
      expect(resumed).to eq("00000000-0000-4000-8000-000000000001")
      expect(model_flag).to eq("claude-sonnet-5-5")
    end

    it "interrupts claude once a round's results take the next request over the threshold, and compacts, resuming the session" do
      model.update!(auto_compact_at: 1_000)
      ask("What's Ruby's version?", :tool_call, interrupt_wait: 5)

      expect(chat.status).to eq("generating")
      expect(compaction).to have_attributes(trigger: "mid_reply", trigger_tokens: be > 1_000)
      expect(replies.size).to eq(1)
      expect(replies.sole).to have_attributes(interrupted: false)
      expect(chat.tool_calls.sole).to have_attributes(status: "done")
      interrupt = JSON.parse(File.readlines(File.join(config_dir, "stdin.jsonl")).last)
      expect(interrupt).to include("type" => "control_request", "request" => {"subtype" => "interrupt"})
      expect(chat.claude_session_id).to eq("00000000-0000-4000-8000-000000000002")

      claude_replies(config_dir, :plain)
      reply
      expect(resumed).to eq("00000000-0000-4000-8000-000000000002")
      expect(compaction.content).to eq("Paris.")
      expect(chat.messages.last).to have_attributes(role: "user", content: include("as it neared the model's context", "What's Ruby's version?"))
    end

    it "compacts the chat when claude finds the session too long for the model, without recording its complaint" do
      ask("What's the capital of France?", :plain)
      ask("And of Spain?", :blocking_limit)

      expect(chat.status).to eq("generating")
      expect(compaction).to have_attributes(trigger: "overflow", content: "")
      expect(replies.map(&:content)).to eq(["Paris."])
    end

    it "fails, saying how to go on, when the chat doesn't compact by itself" do
      chat.update!(auto_compact: false)
      ask("What's the capital of France?", :blocking_limit)

      expect(chat).to have_attributes(status: "failed",
        error: "The chat's too long for Claude Sonnet 5.5. Compact it (⋮ or /compact), or turn on auto-compaction.")
      expect(replies).to be_empty
    end

    it "gives a new session the conversation, without the compaction, when the chat has no session to resume" do
      ask("What's the capital of France?", :plain)
      File.delete(session_file)
      compact(:plain)

      expect(resumed).to be_nil
      expect(sent).to start_with("The conversation so far, carried over from another model or session:\n\n<previous_conversation>\n")
        .and end_with("</previous_conversation>\n\n#{Compaction.prompt}")
      expect(sent).not_to include("compaction")
      expect(chat.status).to eq("idle")
    end
  end
end
