require "rails_helper"
require "support/claude_reply_context"

# A Claude chat's reply, end to end: answers, tools, failures and limits (see spec/support/claude_reply_context.rb)
RSpec.describe ClaudeReply do
  include_context "a Claude reply"

  it "records a plain answer, with its token figures, from the message's final usage" do
    ask("What's the capital of France?", :plain)

    expect(chat).to have_attributes(status: "idle", error: nil)
    expect(replies.sole).to have_attributes(content: "Paris.", thinking: nil, llm_model_name: "claude-sonnet-5-5", interrupted: false,
      input_tokens: 2 + 1346, output_tokens: 6, cached_tokens: 0, context_tokens: 1354, context_length: 1_000_000)
    expect(replies.sole.first_token_at).to be_present
  end

  it "sends claude my message, with rbbot's prompt, in the chat's own directory, with only what it needs of the environment" do
    ENV["ANTHROPIC_API_KEY"] = "sk-ant-api-secret"
    ask("What's the capital of France?", :plain)

    call = claude_call
    expect(JSON.parse(call["stdin"])).to eq("type" => "user", "message" => {"role" => "user", "content" => "What's the capital of France?"})
    expect(call["argv"].each_cons(2).to_h).to include("--model" => "claude-sonnet-5-5", "--effort" => "medium")
    expect(call["argv"][call["argv"].index("--system-prompt") + 1]).to include("You are rbbot", "- Working directory: #{directory}", "Use mcp__rbbot__read_file to read a file")
    expect(call["env"].keys).to match_array(%w[HOME USER LANG PATH CLAUDE_CONFIG_DIR DISABLE_AUTOUPDATER
      CLAUDE_CODE_DISABLE_AUTO_MEMORY CLAUDE_CODE_DISABLE_ADVISOR_TOOL CLAUDE_CODE_DISABLE_CLAUDE_MDS DISABLE_AUTO_COMPACT DISABLE_COMPACT])
    expect(File.directory?(ClaudeCli.chat_directory(chat.id))).to be(true)
  ensure
    ENV.delete("ANTHROPIC_API_KEY")
  end

  it "gives the model the images I attached with my message, and leaves the rest to read_attachment" do
    png = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b + [1100, 700].pack("NN") + "\x08\x02\x00\x00\x00 pixels".b
    project.uploads.attach(io: StringIO.new(png), filename: "shot.png", content_type: "image/png", identify: false)
    project.uploads.attach(io: StringIO.new("a log"), filename: "app.log", content_type: "text/plain", identify: false)
    shot, log = project.uploads.includes(:blob).order(:id).to_a
    content = "What's wrong here?\n#{Attachments.attached_line(shot)}\n#{Attachments.attached_line(log)}\n"
    ask(content, :plain)

    expect(sent).to eq([
      {"type" => "text", "text" => content},
      {"type" => "text", "text" => "Image: shot.png (PNG, 1100×700, 36 Bytes), attached as attachment:#{shot.id}:"},
      {"type" => "image", "source" => {"type" => "base64", "media_type" => "image/png", "data" => [png].pack("m0")}}
    ])
    expect(replies.sole.content).to eq("Paris.")
  end

  it "records the model's thinking, and its rate" do
    ask("Is 53 × 79 − 31 × 67 prime?", :thinking)

    expect(replies.sole).to have_attributes(content: "2110, no.", output_tokens: 44)
    expect(replies.sole.thinking).to start_with("I'm multiplying 53 by 79 and 31 by 67")
    expect(replies.sole.tokens_per_second).to be > 0
  end

  it "learns the model's context length from the result, and when the login expires" do
    model.update!(context_length: 200_000)
    ask("What's the capital of France?", :plain)

    expect(model.reload.context_length).to eq(1_000_000)
    expect(replies.sole.context_length).to eq(1_000_000)
    expect(server.reload.account["loginExpiresAt"]).to eq("2026-12-01T00:00:00.000Z")
  end

  describe "a message I queue while it replies" do
    def queue_and_reply(content, stream)
      claude_replies(config_dir, stream)
      chat.ask!("What's Ruby's version?")
      chat.queue!(content)
      reply
    end

    def transcript = chat.messages.map { [it.role, it.content] }

    # What was written to claude after my first message
    def written = File.readlines(File.join(config_dir, "stdin.jsonl")).map { JSON.parse(it).dig("message", "content") }

    it "is written to claude as a call ends, so the model has it with the round's results" do
      queue_and_reply("Then lint it", :tool_call)

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(written).to eq(["Then lint it"])
      expect(transcript).to eq([["user", "What's Ruby's version?"], ["assistant", ""], ["user", "Then lint it"], ["assistant", "Ruby version is 4.0.9."]])
      expect(replies.first.tool_calls.sole).to have_attributes(status: "done")
      expect(chat.queued_messages).to be_empty
      expect(claude_runs.size).to eq(1)
      expect(chat.claude_session_message_id).to eq(chat.messages.last.id)
    end

    it "is answered in another turn of the same claude, once the model's answered" do
      queue_and_reply("And Spain's?", :plain)

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(written).to eq(["And Spain's?"])
      expect(transcript).to eq([["user", "What's Ruby's version?"], ["assistant", "Paris."], ["user", "And Spain's?"], ["assistant", "Paris."]])
      expect(chat.queued_messages).to be_empty
      expect(claude_runs.size).to eq(1)
    end

    it "isn't written to claude once I've cancelled it" do
      claude_replies(config_dir, :tool_call)
      chat.ask!("What's Ruby's version?")
      chat.queue!("Then lint it").destroy!
      reply

      expect(chat.status).to eq("idle")
      expect(File.exist?(File.join(config_dir, "stdin.jsonl"))).to be(false)
      expect(chat.messages.where(role: "user").count).to eq(1)
    end
  end

  describe "the init check" do
    it "stops claude when it offers a tool that isn't rbbot's" do
      ask("Hi", :plain, extra_tool: "Bash")

      expect(chat).to have_attributes(status: "failed", error: "claude offered the model tools that aren't rbbot's (Bash), so it was stopped.")
      expect(replies).to be_empty
      expect(gone?(claude_call["pid"])).to be(true)
    end

    it "stops claude when an API key reached it" do
      ask("Hi", :plain, api_key_source: "ANTHROPIC_API_KEY")
      expect(chat).to have_attributes(status: "failed", error: include("An API key reached claude", %("ANTHROPIC_API_KEY")))
    end

    it "stops claude when the model calls a tool that isn't rbbot's, later" do
      ask("Hi", :tool_call, rename_tool_use: "mcp__claude_ai_Trello__trelloSearch")

      expect(chat).to have_attributes(status: "failed", error: include("mcp__claude_ai_Trello__trelloSearch, which isn't one of rbbot's tools"))
      expect(chat.tool_calls).to be_empty
    end

    it "goes on when the model calls an rbbot tool without the prefix, which Claude Code refuses, and runs nothing" do
      ask("What's Ruby's version?", :tool_call, rename_tool_use: "execute_ruby")

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(chat.tool_calls).to be_empty
      given = JSON.parse(File.readlines(File.join(config_dir, "tool_results.jsonl")).sole)
      expect(given).to include("is_error" => true, "content" => "<tool_use_error>Error: No such tool available: execute_ruby</tool_use_error>")
      expect(replies.last.content).to eq("Ruby version is 4.0.9.")
    end
  end

  describe "failing" do
    it "says why claude's turn failed, though its subtype is success" do
      ask("Hi", :expired_login)

      expect(chat).to have_attributes(status: "failed", error: start_with("Failed to authenticate: OAuth session expired"))
      expect(replies).to be_empty
    end

    it "asks again whether it's signed in when it isn't, and says how to sign in" do
      sign_out_claude(config_dir)
      ask("Hi", :error_result)

      expect(chat.error).to eq("Not logged in · Please run /login. To sign in, run #{server.login_command} in a terminal here, then send a message to go on.")
      expect(server.reload).to be_signed_out
      expect([chat.messages.pluck(:api_cost_usd).compact, chat.claude_session_cost_usd]).to eq([[], nil])
    end

    it "says how claude ended, when it ends before its result" do
      ask("Hi", :plain, exit: {status: 3, stderr: "Error: it broke\n"})
      expect(chat).to have_attributes(status: "failed", error: "claude exited with status 3 before it finished: Error: it broke")
    end

    it "says when claude can't be found" do
      allow(Rails.configuration.x).to receive(:claude_path).and_return("/nonexistent/claude")
      ask("Hi", :plain)
      expect(chat).to have_attributes(status: "failed", error: "Couldn't find claude at /nonexistent/claude. Is Claude Code installed?")
    end

    it "needs a model that can be used" do
      model.update!(enabled: false)
      ask("Hi", :plain)
      expect(chat).to have_attributes(status: "failed", error: include("claude-sonnet-5-5", "Pick another"))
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

    it "gives claude the skill before my message, recorded as a call of activate_skill, and never again" do
      ask("/tidy the desk", :plain)

      activated, answer = replies
      call = activated.tool_calls.sole
      expect(call).to have_attributes(name: "activate_skill", arguments: {"name" => "tidy"}, status: "done")
      expect(call.result).to include(%(<skill_content name="tidy">), "Put everything away.")
      expect(sent).to eq("I activated the tidy skill for this message, which gave:\n\n#{call.result.strip}\n\n/tidy the desk")
      expect(chat).to have_attributes(status: "idle", activated_skills: ["tidy"], claude_session_message_id: answer.id)

      ask("Thanks", :plain)
      expect(sent).to eq("Thanks")

      # A new session is told of it once, as the call it's recorded as
      File.delete(session_file)
      ask("Again", :plain)
      expect(sent.scan(%(<skill_content name="tidy">)).size).to eq(1)
      expect(sent).to include(%(<tool_call name="mcp__rbbot__activate_skill">\n<arguments>{"name":"tidy"}</arguments>))
    end
  end

  describe "usage limits" do
    def status_line
      Nokogiri::HTML.fragment(ApplicationController.render(ChatStatusComponent.new(chat: chat.reload), layout: false))
    end

    it "keeps each turn's windows on the server, which the chat's status line shows, warning colored past 80%" do
      ask("Hi", :plain, rate_limit: {five_hour: 0.19, seven_day: 0.85})

      expect(server.reload.usage_limits).to include("status" => "allowed", "window" => "five_hour",
        "windows" => {"five_hour" => include("used" => 0.19, "status" => "allowed"), "seven_day" => include("used" => 0.85, "status" => "allowed")})
      expect(server.usage_limits_at).to be_within(1.minute).of(Time.current)
      limits = status_line.at_css(".chat-limits")
      expect(limits.text).to eq("Session 19% · Week 85%")
      expect(limits.css(".text-warning").map(&:text)).to eq(["Week 85%"])
      expect(status_line.at_css(".chat-stats").text).to include("1k / 1M")
    end

    it "shows them on the server's page as they come" do
      claude_replies(config_dir, :plain)
      chat.ask!("Hi")
      expect { reply }.to have_broadcasted_to(server.to_gid_param).with(a_string_including("usage_limits_model_server_#{server.id}", "Session", "13% used"))
    end

    it "isn't shown for a chat on another server's model" do
      ask("Hi", :plain)
      ollama = ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |ollama| ollama.save!(validate: false) }
      chat.update!(llm_model: ollama.llm_models.create!(model_id: "qwen3:30b", enabled: true))
      expect(status_line.at_css(".chat-limits")).to be_nil
    end

    it "fails the reply when a limit's been hit, saying which, and when it resets in my time" do
      ask("Hi", :plain, rate_limit: {status: "rejected", window: "five_hour", five_hour: 1.0, resets_in: 2.hours.to_i + 60})

      resets_at = Time.zone.parse(server.reload.usage_limits["resets_at"])
      expect(resets_at).to be_within(1.minute).of(2.hours.from_now)
      expect(chat.status).to eq("failed")
      expect(chat.error).to match(/\AClaude's five-hour limit has been reached\. It resets (at|on \w+day at) \d{1,2}:\d\d [AP]M, in about 2 hours: send a message then to go on\.\z/)
      expect(chat.error).to include(resets_at.localtime.strftime("%-l:%M %p"))
      expect(chat.claude_session_id).to eq("00000000-0000-4000-8000-000000000001")
      expect(gone?(claude_call["pid"])).to be(true)
    end
  end

  describe "ChatReplyJob" do
    it "replies through claude for a Claude model, and RubyLLM otherwise" do
      expect(ClaudeReply).to receive(:new).with(chat).and_return(instance_double(ClaudeReply, run: nil))
      ChatReplyJob.perform_now(chat.id)

      ollama = ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) }
      chat.update!(llm_model: ollama.llm_models.create!(model_id: "qwen3:30b", enabled: true))
      expect(ChatReply).to receive(:new).with(chat).and_return(instance_double(ChatReply, run: nil))
      ChatReplyJob.perform_now(chat.id)
    end
  end
end
