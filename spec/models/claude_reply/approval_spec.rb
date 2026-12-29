require "rails_helper"
require "support/claude_reply_context"

# A Claude reply's calls waiting on my approval, and stopping it (see spec/support/claude_reply_context.rb)
RSpec.describe ClaudeReply do
  include_context "a Claude reply"

  describe "approval" do
    before { chat.update!(auto_run: false) }

    it "waits on me for a script, then runs it once I approve" do
      start("What's Ruby's version?", :tool_call)
      call = waiting_call

      expect(call.question).to eq("Run this script?\n\n```ruby\nputs RUBY_VERSION\n```")
      expect(chat.reload.status).to eq("waiting")
      expect(Script.count).to eq(0)
      expect { expect(chat.decide!(call, "run")).to be(true) }.not_to have_enqueued_job(ChatReplyJob)
      finish

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(call.reload).to have_attributes(status: "done", decision: "run", result: include("Exit status 0", HostRuby.version))
      expect(call.scripts.sole).to have_attributes(status: "ran", stdout: "#{HostRuby.version}\n")
      expect(claude_tool_results(config_dir).sole["content"]).to include(HostRuby.version)
      expect(replies.last.content).to eq("Ruby version is 4.0.9.")
    end

    it "tells the model why I rejected one, and records the script declined, as a RubyLLM chat does" do
      start("What's Ruby's version?", :tool_call)
      chat.decide!(waiting_call, "reject", "Print 2")
      finish

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.sole).to have_attributes(status: "done", decision: "reject", reason: "Print 2", result: "The script wasn't run: Print 2.")
      expect(Script.sole).to have_attributes(status: "declined", note: "Print 2", tool_call_id: chat.tool_calls.sole.id)
      expect(claude_tool_results(config_dir).sole).to include("content" => "The script wasn't run: Print 2.")
    end

    it "asks about parallel calls one after the other" do
      start("Print 6*7 and the platform, at once", :parallel)
      first = waiting_call
      expect(chat.tool_calls.map(&:status)).to eq(%w[waiting pending])

      chat.decide!(first, "run")
      second = waiting_call(except: first.id)
      expect(first.reload).to have_attributes(status: "done", result: include("42"))
      expect(chat.reload.status).to eq("waiting")
      chat.decide!(second, "run")
      finish

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.map(&:status)).to eq(%w[done done])
      expect(chat.scripts.map(&:stdout)).to eq(["42\n", "#{RUBY_PLATFORM}\n"])
    end

    it "runs the next calls on their own once I turn auto-run on mid-reply" do
      start("Print 6*7 and the platform, at once", :parallel)
      first = waiting_call
      chat.update!(auto_run: true)
      chat.decide!(first, "run")
      finish

      expect(chat.status).to eq("idle")
      expect(chat.tool_calls.map { [it.status, it.decision] }).to eq([["done", "run"], ["done", nil]])
      expect(chat.scripts.map(&:stdout)).to eq(["42\n", "#{RUBY_PLATFORM}\n"])
    end

    it "answers a call with the rejection when I send a message instead, and leaves the chat to the next reply" do
      start("What's Ruby's version?", :tool_call)
      call = waiting_call
      pid = claude_call["pid"]
      claude_replies(config_dir, :plain)
      expect { chat.reload.ask!("Never mind. What's the capital of France?") }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      finish

      expect(chat).to have_attributes(status: "generating", error: nil)
      expect(call.reload).to have_attributes(status: "stopped", result: "I sent a message instead of answering.")
      expect(call.scripts.sole).to have_attributes(status: "declined", note: "I sent a message instead of answering.")
      expect(claude_tool_results(config_dir).sole["content"]).to eq("The script wasn't run: I sent a message instead of answering.")
      expect(replies.sole).not_to be_interrupted
      expect(gone?(pid)).to be(true)
      expect(ChatReply.running?(chat.id)).to be(false)

      # The session has the rejection, and goes on with my message alone
      expect(chat.reload).to have_attributes(claude_session_id: "00000000-0000-4000-8000-000000000002", claude_session_message_id: call.message_id)
      reply
      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(chat.messages.map { |message| [message.role, message.content.to_s.first(20)] }).to eq(
        [["user", "What's Ruby's versio"], ["assistant", ""], ["user", "Never mind. What's t"], ["assistant", "Paris."]]
      )
      expect(resumed).to eq("00000000-0000-4000-8000-000000000002")
      expect(sent).to eq("Never mind. What's the capital of France?")
      expect(chat.claude_session_message_id).to eq(replies.last.id)
    end

    it "stops waiting when I press Stop" do
      start("What's Ruby's version?", :tool_call)
      call = waiting_call
      chat.reload.stop!
      finish

      expect(chat.status).to eq("interrupted")
      expect(call.reload).to have_attributes(status: "stopped", result: "Stopped before it ran.")
      expect(call.scripts.sole).to have_attributes(status: "declined", note: "Stopped")
      expect(gone?(claude_call["pid"])).to be(true)
      expect(ChatReply.running?(chat.id)).to be(false)
    end

    it "gives up waiting when Claude Code does, and runs nothing later" do
      start("What's Ruby's version?", :tool_call, abandon: 1)
      call = waiting_call
      finish

      expect(chat).to have_attributes(status: "idle", error: nil)
      expect(call.reload).to have_attributes(status: "stopped", result: "MCP error -32001: Request timed out")
      expect(call.scripts.sole).to have_attributes(status: "declined", note: "MCP error -32001: Request timed out")
      expect(chat.decide!(call, "run")).to be(false)
      expect(Script.count).to eq(1)
      expect(replies.last.content).to eq("Ruby version is 4.0.9.")
    end
  end

  describe "stopping" do
    it "stops claude, keeping what came" do
      claude_replies(config_dir, :thinking, hang: true)
      chat.ask!("Is it prime?")
      thread = Thread.new { reply }
      until_true { Message.where(chat: chat, role: "assistant").exists? && claude_call }
      expect(ChatReply.stop(chat.id)).to be(true)
      thread.join(10)

      expect(chat.reload.status).to eq("interrupted")
      expect(replies.sole).to be_interrupted
      expect(gone?(claude_call["pid"])).to be(true)
      expect(ChatReply.running?(chat.id)).to be(false)
    end

    it "stops a running script" do
      start("Sleep", :tool_call, tool_input: {code: "sleep 30"})
      until_true { Script.where(status: "running").exists? }
      chat.reload.stop!
      finish

      expect(chat.status).to eq("interrupted")
      expect(Script.sole.status).to eq("stopped")
      expect(chat.tool_calls.sole).to have_attributes(status: "stopped", result: start_with("Stopped after"))
      expect(replies.sole).not_to be_interrupted
      expect(gone?(claude_call["pid"])).to be(true)
    end

    it "stops a script I approved" do
      chat.update!(auto_run: false)
      start("Sleep", :tool_call, tool_input: {code: "sleep 30"})
      chat.decide!(waiting_call, "run")
      until_true { Script.where(status: "running").exists? }
      chat.reload.stop!
      finish

      expect(chat.status).to eq("interrupted")
      expect(chat.tool_calls.sole).to have_attributes(status: "stopped", decision: "run", result: start_with("Stopped after"))
      expect(gone?(claude_call["pid"])).to be(true)
    end
  end
end
