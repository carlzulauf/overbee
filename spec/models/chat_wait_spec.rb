require "rails_helper"

RSpec.describe ChatWait do
  include ActiveJob::TestHelper

  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:project) { hosts(:local).projects.create!(key: "app", directory:) }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3.6:35b", enabled: true) }
  let(:chat) { project.chats.create!(llm_model: model, title: "Ship it") }

  after { FileUtils.rm_rf(directory) }

  def wait_on(minutes: 30, condition: nil, every: nil, note: "Merge PR 13 if CI's green")
    described_class.start!(chat:, note:, minutes:, condition:, every:)
  end

  # A tick's checks run on threads of their own; here they run in the test's
  def run_checks_inline
    allow(described_class).to receive(:in_background) { |_wait, &check| check.call }
  end

  describe ".start!" do
    it "sets the chat's wait, replacing the one it had" do
      first = wait_on(minutes: 10)
      second = travel_to(Time.zone.parse("2026-12-28 12:00")) { wait_on(minutes: 90, condition: "false", every: 5) }

      expect(first.reload.status).to eq("replaced")
      expect(chat.pending_wait).to eq(second)
      expect(second.wake_at).to eq(Time.zone.parse("2026-12-28 13:30"))
      expect(second.check_every).to eq(ChatWait::EVERY.min)
      expect(second.next_check_at).to eq(Time.zone.parse("2026-12-28 12:00:15"))
    end

    it "checks nothing without a condition" do
      expect(wait_on).to have_attributes(condition: nil, check_every: nil, next_check_at: nil)
    end
  end

  describe ".tick" do
    it "wakes the chat once its time's up, starting the model's reply with its note" do
      wait = wait_on(minutes: 30)
      described_class.tick
      expect(wait.reload.status).to eq("waiting")

      travel(31.minutes) do
        expect { described_class.tick }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      end
      expect(wait.reload).to have_attributes(status: "woke", woke_because: "time")
      content = chat.messages.last.content
      expect(content).to start_with("#{Chat::SENT_BY_OVERBEE} The wait you set at ")
      expect(content).to include("is over: its time ran out at ", "Your note for when it ended: Merge PR 13 if CI's green", "Carry on from where you left off.")
    end

    it "wakes a chat that's replying into its queue" do
      wait_on(minutes: 1)
      chat.update!(status: "generating")
      travel(2.minutes) do
        expect { described_class.tick }.not_to have_enqueued_job(ChatReplyJob)
      end
      expect(chat.queued_messages.sole.content).to include("Merge PR 13")
    end

    it "keeps waiting through my messages, which don't end it" do
      wait = wait_on(minutes: 60)
      chat.ask!("Can you rename the method while we wait?")
      expect(wait.reload.status).to eq("waiting")
    end

    it "runs the condition when it's due, and wakes the chat once it's true" do
      run_checks_inline
      File.write(File.join(directory, "status"), "pending")
      wait = wait_on(condition: %(puts File.read("status"); File.read("status") == "done"), every: 15)

      travel(16.seconds) { described_class.tick }
      expect(wait.reload).to have_attributes(status: "waiting", checks_count: 1, failed_checks: 0, last_output: "pending")

      File.write(File.join(directory, "status"), "done")
      travel(1.minute) do
        expect { described_class.tick }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      end
      expect(wait.reload).to have_attributes(status: "woke", woke_because: "condition", checks_count: 2)
      expect(chat.messages.last.content).to include("its condition came true at ", "after 2 checks", "The condition's last output:\n\n```\ndone\n```")
    end

    it "gives up on a condition that fails #{ChatWait::ERROR_LIMIT} checks in a row, saying why" do
      run_checks_inline
      wait = wait_on(condition: %(raise "no gh here"), every: 15)
      ChatWait::ERROR_LIMIT.times { |n| travel((n + 1) * 2.minutes) { described_class.tick } }

      expect(wait.reload).to have_attributes(status: "woke", woke_because: "error", failed_checks: ChatWait::ERROR_LIMIT)
      expect(chat.messages.last.content).to include("its condition failed 3 checks in a row, the last because it exited 1", "no gh here (RuntimeError)")
    end

    it "starts each check once, however many ticks see it due" do
      wait = wait_on(condition: "false", every: 15)
      travel(16.seconds) do
        expect(wait.claim_check!).to be(true)
        expect(wait.claim_check!).to be(false)
      end
    end
  end

  describe "#wake!" do
    it "wakes the chat once, whatever else ends the wait at the same moment" do
      wait = wait_on
      expect(wait.wake!("now")).to be(true)
      expect(wait.wake!("time")).to be(false)
      expect(wait.cancel!).to be(false)
      expect(chat.messages.where(role: "user").count).to eq(1)
      expect(chat.messages.last.content).to include("I woke you early, at ")
    end

    it "queues the message for a chat whose model can't be used, rather than failing" do
      chat.update!(llm_model: nil)
      wait_on.wake!("now")
      expect(chat.queued_messages.sole.content).to include("Merge PR 13")
    end
  end

  it "is cancelled with its chat's archive, without waking it" do
    wait = wait_on
    chat.archive!
    expect(wait.reload.status).to eq("cancelled")
    expect(chat.messages).to be_empty
  end

  it "says a time with its date when it's not today, and its year when it's not this year" do
    wait = wait_on
    travel_to(Time.zone.parse("2026-12-28 18:00")) do
      expect(wait.clock(Time.zone.parse("2026-12-28 18:30"))).to eq(Time.zone.parse("2026-12-28 18:30").localtime.strftime("%H:%M %Z"))
      expect(wait.clock(Time.zone.parse("2026-12-30 09:00"))).to eq(Time.zone.parse("2026-12-30 09:00").localtime.strftime("%b %-d %H:%M %Z"))
      expect(wait.clock(Time.zone.parse("2027-06-01 09:00"))).to eq(Time.zone.parse("2027-06-01 09:00").localtime.strftime("%b %-d 2027 %H:%M %Z"))
    end
  end

  it "is in the chat's JSON while it's waiting" do
    wait = wait_on(condition: "false")
    expect(ChatPayload.chat(chat)[:wait]).to include(id: wait.id, note: "Merge PR 13 if CI's green", condition: "false", check_every: 60, checks: 0)
    wait.cancel!
    expect(ChatPayload.chat(chat)[:wait]).to be_nil
  end
end
