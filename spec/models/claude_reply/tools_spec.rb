require "rails_helper"
require "support/claude_reply_context"

# A Claude reply's tools, called through MCP (see spec/support/claude_reply_context.rb)
RSpec.describe ClaudeReply do
  include_context "a Claude reply"

  describe "tools" do
    it "runs a call through MCP, and records it with its script, under rbbot's name" do
      ask("What's Ruby's version?", :tool_call)

      expect(chat.status).to eq("idle")
      asking, answer = replies
      call = asking.tool_calls.sole
      expect(call).to have_attributes(call_id: "toolu_01Di52AcjakZWoMLkU8Ckxgq", name: "execute_ruby", status: "done",
        arguments: {"code" => "puts RUBY_VERSION"})
      expect(call.result).to include("Exit status 0", HostRuby.version)
      expect(call.scripts.sole).to have_attributes(status: "ran", stdout: "#{HostRuby.version}\n", chat_id: chat.id, model: "claude-sonnet-5-5")
      expect(asking).to have_attributes(output_tokens: 69, input_tokens: 2 + 662 + 703, cached_tokens: 703)
      expect(answer.content).to eq("Ruby version is 4.0.9.")
    end

    it "shows the model an image it reads, recording the call's result as its line of text" do
      png = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b + [1100, 700].pack("NN") + "\x08\x02\x00\x00\x00 pixels".b
      File.binwrite(File.join(directory, "shot.png"), png)
      ask("What's in shot.png?", :tool_call, rename_tool_use: "mcp__rbbot__read_file", tool_input: {path: "shot.png"})

      call = replies.first.tool_calls.sole
      expect(call).to have_attributes(name: "read_file", status: "done", result: "Image: shot.png (PNG, 1100×700, 36 Bytes)")
      expect(call.scripts.sole.stdout).to eq("IMAGE image/png 36 1100 700 [its base64 isn't kept]")
      # Its blocks as they came, which claude_tool_results joins as text
      given = JSON.parse(File.readlines(File.join(config_dir, "tool_results.jsonl")).sole)
      expect(given["content"]).to eq([
        {"type" => "text", "text" => "Image: shot.png (PNG, 1100×700, 36 Bytes)"},
        {"type" => "image", "data" => [png].pack("m0"), "mimeType" => "image/png"}
      ])
    end

    it "runs parallel calls one after the other" do
      ask("Print 6*7 and the platform, at once", :parallel)

      calls = replies.first.tool_calls
      expect(calls.map { |call| [call.arguments["code"], call.status] }).to eq([["puts 6*7", "done"], ["puts RUBY_PLATFORM", "done"]])
      expect(calls.first.result).to include("42")
      expect(calls.second.result).to include(RUBY_PLATFORM)
      expect(chat.scripts.map(&:stdout)).to eq(["42\n", "#{RUBY_PLATFORM}\n"])
      expect(replies.last.content).to start_with("The first call printed 42")
    end

    it "waits for a call's tool_use to be read before running it" do
      claude_replies(config_dir, :tool_call)
      chat.ask!("What's Ruby's version?")
      reply = ClaudeReply.new(chat.reload)
      allow(reply).to receive(:register_call).and_wrap_original do |original, *arguments|
        sleep 0.5
        original.call(*arguments)
      end
      reply.run

      expect(chat.reload.status).to eq("idle")
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: include("Exit status 0"))
    end

    it "doesn't run a call whose tool_use it never reads" do
      stub_const("ClaudeReply::CALL_WAIT", 0.2)
      claude_replies(config_dir, :tool_call)
      chat.ask!("What's Ruby's version?")
      reply = ClaudeReply.new(chat.reload)
      allow(reply).to receive(:register_call)
      expect(Rails.logger).to receive(:error).with(/claude called execute_ruby \(toolu_01Di52AcjakZWoMLkU8Ckxgq\), which its stream didn't have/)
      reply.run

      expect(chat.reload.status).to eq("idle")
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: "Error: execute_ruby couldn't be matched to a call of the model's, so it wasn't run.")
      expect(chat.scripts).to be_empty
    end

    it "gives the model a bad call's error, and goes on" do
      ask("Run something", :tool_call, tool_input: {})

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: "Error: mcp__rbbot__execute_ruby needs code.")
    end

    it "records a call Claude Code answered itself, as when it refuses one" do
      ask("Run something", :tool_call, refuse: "Permission to use mcp__rbbot__execute_ruby has been denied.")

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.sole).to have_attributes(status: "done", result: "Permission to use mcp__rbbot__execute_ruby has been denied.")
      expect(chat.scripts).to be_empty
    end

    it "stops a model that keeps making bad calls" do
      ask("Run something", :tool_call, tool_input: {}, rounds: 5)

      expect(chat).to have_attributes(status: "failed", error: "The model made 3 bad tool calls in a row, so it was stopped.")
      expect(chat.tool_calls.map(&:status)).to eq(%w[done done done])
      expect(gone?(claude_call["pid"])).to be(true)
    end

    it "lets a model run as many rounds of tools as it likes" do
      ask("Go", :tool_call, tool_input: {code: "puts 1"}, rounds: 30)

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.map(&:status)).to eq(%w[done] * 30)
      expect(chat.scripts.count).to eq(30)
    end
  end
end
