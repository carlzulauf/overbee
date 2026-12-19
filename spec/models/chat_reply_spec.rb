require "rails_helper"
require "support/host_ruby"
require "ruby_llm/test_helper"

# A chat's reply, with the model's replies scripted by RubyLLM::TestHelper
# and its scripts run for real, here
RSpec.describe ChatReply do
  include RubyLLM::TestHelper
  include ActiveJob::TestHelper

  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:project) { hosts(:local).projects.create!(key: "scratch", directory: directory) }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true, context_length: 32768) }
  # Probed already, so most examples don't run the probe
  let(:environment) { {"hostname" => "local", "os" => "Linux", "kernel" => "Linux", "ruby" => "ruby 4", "user" => "carl", "home" => Dir.home, "directory" => directory, "time" => "now", "skills" => {}} }
  let(:chat) { project.chats.create!(llm_model: model, environment: environment) }

  after { FileUtils.rm_rf(directory) }

  def ask(content)
    chat.ask!(content)
    reply
  end

  def reply
    ChatReply.new(chat.reload).run
    chat.reload
  end

  def last_reply = chat.messages.where(role: "assistant").last

  it "streams the reply into a message, with its token figures" do
    stub_replies "Hello there, how are you?", interval: 0.01
    ask("Hi")

    expect(chat.status).to eq("idle")
    expect(last_reply).to have_attributes(content: "Hello there, how are you?", llm_model_name: "qwen3:30b", interrupted: false,
      input_tokens: 1, output_tokens: 1, context_tokens: 2, context_length: 32768)
    expect(last_reply.first_token_at).to be < last_reply.last_token_at
    expect(last_reply.tokens_per_second).to be > 0
  end

  it "broadcasts the message as it grows, and the chat's status" do
    stub_replies "One two three four five six", interval: 0.06
    chat.ask!("Count")
    expect { reply }.to have_broadcasted_to(chat.to_gid_param).at_least(3).times
  end

  it "says it in the system prompt how to work, and where" do
    stub_replies "OK"
    llm = nil
    allow(ChatReply).to receive(:client).and_wrap_original { |original, *args| llm = original.call(*args) }
    ask("Hi")
    system = llm.messages.find { |message| message.role == :system }.content
    expect(system).to include("execute_ruby", "readable Ruby", "- Host: local, Linux", "- Working directory: #{directory}")

    # What rbbot --system-prompt shows is what was sent
    context = Rbbot::Context.new(host: project.host, directory: directory, chat: chat)
    context.environment = chat.reload.environment
    prompt = Rbbot::SystemPrompt.new(context)
    expect(system).to eq(prompt.instructions)
    expect(llm.tools.values.map { {name: it.name, description: it.description, parameters: it.parameters_schema} }).to eq(prompt.tools)
  end

  it "probes the host once, and keeps what it found on the chat" do
    chat.update!(environment: nil)
    stub_replies "OK"
    ask("Hi")
    expect(chat.environment).to include("directory" => directory, "ruby" => HostRuby.description)
    expect(chat.scripts.map(&:tool)).to eq(["probe"])

    ask("Again")
    expect(chat.scripts.count).to eq(1)
  end

  it "runs a script on auto-run, and records it with its tool call" do
    File.write(File.join(directory, "a.rb"), "")
    chat.update!(auto_run: true)
    stub_replies tool_call(:execute_ruby, code: "puts Dir.children('.').size"), "There's 1 file."
    ask("How many files?")

    expect(chat.status).to eq("idle")
    asking, answer = chat.messages.where(role: "assistant").to_a
    call = asking.tool_calls.sole
    expect(call).to have_attributes(name: "execute_ruby", status: "done", arguments: {"code" => "puts Dir.children('.').size"})
    expect(call.result).to include("Exit status 0", "1\n")
    expect(call.scripts.sole).to have_attributes(status: "ran", stdout: "1\n", chat_id: chat.id, model: "qwen3:30b")
    expect(answer.content).to eq("There's 1 file.")
  end

  it "broadcasts a running script's output as it comes" do
    stub_const("ChatReply::OUTPUT_INTERVAL", 0.05)
    chat.update!(auto_run: true)
    stub_replies tool_call(:execute_ruby, code: "puts 'first'\nsleep 0.5\nputs 'second'\nsleep 0.5\n"), "Done."
    chat.ask!("Go")
    expect { reply }.to have_broadcasted_to(chat.to_gid_param).with(a_string_including("Output so far", "first")).at_least(:once)
    expect(chat.tool_calls.sole.script.stdout).to eq("first\nsecond\n")
  end

  describe "a message I queue while it replies" do
    let(:llm) { @llm }

    before do
      chat.update!(auto_run: true)
      allow(ChatReply).to receive(:client).and_wrap_original { |original, *args| @llm = original.call(*args) }
    end

    def queue_and_reply(content)
      chat.ask!("Go")
      chat.queue!(content)
      reply
    end

    def transcript = chat.messages.map { [it.role, it.content] }

    it "is given to the model with the results of the round that's running" do
      stub_replies tool_call(:execute_ruby, code: "puts 1"), "Ran it, and linted."
      queue_and_reply("Then lint it")

      expect(chat.status).to eq("idle")
      expect(transcript).to eq([["user", "Go"], ["assistant", ""], ["user", "Then lint it"], ["assistant", "Ran it, and linted."]])
      expect(chat.messages.second.tool_calls.sole).to have_attributes(status: "done")
      expect(llm.messages.map(&:role)).to eq(%i[system user assistant tool user assistant])
      expect(chat.queued_messages).to be_empty
    end

    it "is answered too, once the model's answered" do
      stub_replies "Hello.", "Linted."
      queue_and_reply("Then lint it")

      expect(transcript).to eq([["user", "Go"], ["assistant", "Hello."], ["user", "Then lint it"], ["assistant", "Linted."]])
      expect(chat.queued_messages).to be_empty
    end

    it "isn't given to the model once I've cancelled it" do
      stub_replies tool_call(:execute_ruby, code: "puts 1"), "Ran it."
      allow_any_instance_of(ChatReply).to receive(:running).and_wrap_original do |original, *args|
        QueuedMessage.find_each(&:destroy!)
        original.call(*args)
      end
      queue_and_reply("Then lint it")

      expect(transcript).to eq([["user", "Go"], ["assistant", ""], ["assistant", "Ran it."]])
      expect(llm.messages.map(&:role)).to eq(%i[system user assistant tool assistant])
    end

    it "stays queued while a call waits on me, and goes with the round once I've approved it" do
      chat.update!(auto_run: false)
      stub_replies tool_call(:execute_ruby, code: "puts 1"), "Ran it, and linted."
      queue_and_reply("Then lint it")
      expect(chat.status).to eq("waiting")
      expect(chat.queued_messages.sole.content).to eq("Then lint it")

      chat.decide!(chat.tool_calls.sole, "run")
      reply
      expect(chat.status).to eq("idle")
      expect(transcript).to eq([["user", "Go"], ["assistant", ""], ["user", "Then lint it"], ["assistant", "Ran it, and linted."]])
      expect(chat.queued_messages).to be_empty
    end
  end

  describe "a skill typed as /name" do
    let(:skill) { File.join(directory, "skills", "tidy") }
    let(:environment) do
      super().merge("skills" => {"project" => [{"dir" => skill, "frontmatter" => "name: tidy\ndescription: Tidies things"}]})
    end

    before do
      FileUtils.mkdir_p(skill)
      File.write(File.join(skill, "SKILL.md"), "---\nname: tidy\ndescription: Tidies things\n---\nPut everything away.\n")
    end

    it "is activated before the model replies, as a call of activate_skill" do
      stub_replies "Tidied."
      llm = nil
      allow(ChatReply).to receive(:client).and_wrap_original { |original, *args| llm = original.call(*args) }
      ask("/tidy the desk")

      activated, answer = chat.messages.where(role: "assistant").to_a
      call = activated.tool_calls.sole
      expect(call).to have_attributes(name: "activate_skill", arguments: {"name" => "tidy"}, status: "done")
      expect(call.result).to include(%(<skill_content name="tidy">), "Put everything away.")
      expect(chat.activated_skills).to eq(["tidy"])
      expect(answer.content).to eq("Tidied.")
      expect(llm.messages.map(&:role)).to eq(%i[system user assistant tool assistant])
    end

    it "is just a message when there's no such skill" do
      stub_replies "Hm?"
      ask("/nope what")
      expect(chat.tool_calls).to be_empty
    end
  end

  describe "approval" do
    it "waits on me for a script, then runs it once I approve" do
      stub_replies tool_call(:execute_ruby, code: "puts 'approved'"), "Done."
      ask("Say approved")

      expect(chat.status).to eq("waiting")
      call = chat.tool_calls.sole
      expect(call).to have_attributes(status: "waiting", decision: nil, result: nil)
      expect(call.question).to include(%(```ruby\nputs 'approved'\n```))
      expect(Script.count).to eq(0)

      expect { chat.decide!(call, "run") }.to have_enqueued_job(ChatReplyJob)
      reply
      expect(chat.status).to eq("idle")
      expect(call.reload).to have_attributes(status: "done", decision: "run")
      expect(call.result).to include("approved")
      expect(call.scripts.sole).to have_attributes(status: "ran", stdout: "approved\n")
      expect(last_reply.content).to eq("Done.")
    end

    it "runs the waiting call's next calls on their own once I turn auto-run on" do
      stub_replies tool_call(:execute_ruby, code: "puts 1"), tool_call(:execute_ruby, code: "puts 2"), "Done."
      ask("Print 1, then 2")
      first = chat.tool_calls.sole
      expect(first.status).to eq("waiting")

      chat.update!(auto_run: true)
      chat.decide!(first, "run")
      reply

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.map { [it.status, it.decision] }).to eq([["done", "run"], ["done", nil]])
      expect(chat.scripts.where(tool: "execute_ruby").map(&:stdout)).to eq(["1\n", "2\n"])
    end

    it "asks again once I turn auto-run off mid-reply" do
      chat.update!(auto_run: true)
      stub_replies tool_call(:execute_ruby, code: "puts 1"), tool_call(:execute_ruby, code: "puts 2"), "Done."
      # I turn it off while the first script runs
      allow(Rbbot::Context).to receive(:new).and_wrap_original do |original, on_output:, **options|
        original.call(**options, on_output: ->(*args) {
          chat.update_columns(auto_run: false)
          on_output.call(*args)
        })
      end
      ask("Print 1, then 2")

      expect(chat.status).to eq("waiting")
      expect(chat.tool_calls.map(&:status)).to eq(%w[done waiting])
    end

    it "tells the model why I rejected one" do
      stub_replies tool_call(:execute_ruby, code: "puts 1"), "OK, I won't."
      ask("Print 1")
      chat.decide!(chat.tool_calls.sole, "reject", "Print 2")
      reply

      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: "The script wasn't run: Print 2.")
      expect(Script.last).to have_attributes(status: "declined", note: "Print 2")
      expect(last_reply.content).to eq("OK, I won't.")
    end

    it "asks again about an edit whose diff changed after I approved it" do
      path = File.join(directory, "notes.txt")
      File.write(path, "one\n")
      stub_replies tool_call(:edit_file, path: "notes.txt", old_string: "one", new_string: "two"), "Edited."
      ask("Edit it")
      call = chat.tool_calls.sole
      expect(call.question).to include("+two")

      File.write(path, "one\nmore\n")
      chat.decide!(call, "run")
      reply

      expect(chat.status).to eq("waiting")
      expect(call.reload).to have_attributes(status: "waiting", decision: nil)
      expect(call.question).to include("+two", " more")
      expect(File.read(path)).to eq("one\nmore\n")
    end

    it "tries again shortly while the reply before it is still going" do
      chat.update!(status: "generating")
      other = ChatReply.new(chat)
      ChatReply.register(other) do
        expect { ChatReply.new(Chat.find(chat.id)).run }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      end
      expect(chat.messages).to be_empty
    end

    it "goes on with the conversation after a round of tools" do
      chat.update!(auto_run: true)
      stub_replies tool_call(:execute_ruby, code: "puts 1"), "One.", "Still here."
      ask("Print 1")
      ask("And now?")
      expect(chat.status).to eq("idle")
      expect(last_reply.content).to eq("Still here.")
    end
  end

  describe "stopping" do
    it "stops a stream, keeping what came" do
      stub_replies "word " * 100, interval: 0.05
      chat.ask!("Talk")
      thread = Thread.new { reply }
      sleep 0.1 until chat.messages.where(role: "assistant").exists? || !thread.alive?
      sleep 0.2
      expect(ChatReply.stop(chat.id)).to be(true)
      thread.join(5)

      expect(chat.reload.status).to eq("interrupted")
      expect(last_reply).to be_interrupted
      expect(last_reply.content).to start_with("word word")
      expect(ChatReply.running?(chat.id)).to be(false)
    end

    it "stops a running script" do
      chat.update!(auto_run: true)
      stub_replies tool_call(:execute_ruby, code: "sleep 30"), "Done."
      chat.ask!("Sleep")
      thread = Thread.new { reply }
      sleep 0.1 until Script.where(status: "running").exists? || !thread.alive?
      ChatReply.stop(chat.id)
      thread.join(10)

      expect(chat.reload.status).to eq("interrupted")
      expect(Script.last.status).to eq("stopped")
    end

    it "is nothing when no reply is running" do
      expect(ChatReply.stop(chat.id)).to be(false)
    end
  end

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

  it "configures each server's client on its own" do
    openai = ModelServer.new(name: "dwarf", base_url: "http://frix:8080/v1", kind: "openai").tap { |server| server.save!(validate: false) }
    client = ChatReply.client(openai.llm_models.create!(model_id: "deepseek"))
    expect(client.provider.api_base).to eq("http://frix:8080/v1")
    expect(ChatReply.client(model).provider.api_base).to eq("http://frix:11434/v1")
    expect(RubyLLM.config.openai_api_base).to be_nil
  end

  it "switches off the provider's compaction, and RubyLLM's trimming of tool results, since overbee compacts" do
    client = ChatReply.client(model)
    expect(client.instance_variable_get(:@compaction)).to be(false)
    expect(client.instance_variable_get(:@context_budget)).to be_nil
    expect(client.instance_variable_get(:@context_budget_chosen)).to be(true)
  end

  it "sends OpenRouter's provider routing for a model with providers pinned" do
    openrouter = ModelServer.new(name: "OpenRouter", base_url: "https://openrouter.ai/api/v1", kind: "openrouter", api_key: "or-key")
      .tap { |server| server.save!(validate: false) }
    pinned = openrouter.llm_models.create!(model_id: "deepseek/deepseek-v3.2", providers: %w[deepinfra siliconflow])
    completion = stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").to_return(
      status: 200, headers: {"Content-Type" => "application/json"},
      body: {id: "gen-1", model: "deepseek/deepseek-v3.2", choices: [{index: 0, finish_reason: "stop", message: {role: "assistant", content: "Hi"}}],
             usage: {prompt_tokens: 3, completion_tokens: 1}}.to_json
    )

    expect(ChatReply.client(pinned).ask("Hello").content).to eq("Hi")
    expect(completion.with { |request|
      JSON.parse(request.body)["provider"] == {"only" => %w[deepinfra siliconflow], "allow_fallbacks" => false}
    }).to have_been_requested
  end
end
