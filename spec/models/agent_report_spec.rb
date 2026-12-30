require "rails_helper"

RSpec.describe AgentReport do
  include ActiveJob::TestHelper

  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3.6:35b", enabled: true) }
  let(:parent) { project.chats.create!(llm_model: model, title: "Migrate billing", status: "idle") }
  let(:child) { project.chats.create!(llm_model: model, parent:, title: "Route audit") }

  # The child's turn, from the parent's message to its model's reply
  def turn(from: "parent", reply: "Three routes are dead: /old, /legacy and /tmp.")
    child.ask!(Rbbot::Agents.from(parent, "Audit the routes"), origin: from)
    child.messages.create!(role: "assistant", content: reply)
    child.update!(status: "idle")
  end

  def deliver = described_class.deliver_if_due(child)

  it "sends the parent what its agent said last, once a turn the parent started is over, waking it" do
    turn
    expect { deliver }.to have_enqueued_job(ChatReplyJob).with(parent.id)

    message = parent.messages.last
    expect(message.origin).to eq("overbee")
    expect(message.content).to eq(<<~TEXT.strip)
      #{Chat::SENT_BY_OVERBEE} Your agent `route-audit` (qwen3.6:35b) finished its turn. Its report:

      <agent_report agent="route-audit" status="idle">
      Three routes are dead: /old, /legacy and /tmp.
      </agent_report>
    TEXT
    expect(parent.reload.status).to eq("generating")
  end

  it "sends it once" do
    turn
    deliver
    expect { deliver }.not_to change { parent.messages.count }
  end

  it "queues it for a parent that's replying, saying which agents are still working" do
    project.chats.create!(llm_model: model, parent:, title: "Bump gems", status: "generating")
    parent.update!(status: "generating")
    turn
    expect { deliver }.not_to have_enqueued_job(ChatReplyJob)
    expect(parent.queued_messages.sole.content).to end_with("</agent_report>\n\nStill working: `bump-gems`.")
  end

  it "says why it failed" do
    turn(reply: "Reading the routes…")
    child.update!(status: "failed", error: "The server went away.")
    deliver
    expect(parent.messages.last.content).to include("`route-audit` (qwen3.6:35b) failed.", "Reading the routes…\n\nIt failed: The server went away.")
  end

  it "notes a turn the parent started that I put a message into too" do
    turn
    child.update!(turn_origin: "both")
    deliver
    expect(parent.messages.last.content).to include("finished its turn, which had a message from me in it too.")
  end

  it "doesn't report a turn I started, or one still going, waiting on a wait, or asking the parent" do
    turn(from: "me")
    expect(deliver).to be_nil

    turn
    child.update!(status: "generating")
    expect(deliver).to be_nil
    child.update!(status: "waiting")
    expect(deliver).to be_nil

    child.update!(status: "idle")
    child.waits.create!(note: "CI", wake_at: 10.minutes.from_now)
    expect(deliver).to be_nil
    child.waits.each(&:cancel!)

    child.update!(awaiting_parent: true)
    expect(deliver).to be_nil
    expect(parent.messages).to be_empty
  end

  it "reports only what's been said since the last report" do
    turn
    deliver
    parent.reload.update!(status: "idle")
    child.ask!(Rbbot::Agents.from(parent, "And the admin ones?"), origin: "parent")
    child.update!(status: "idle")
    deliver
    expect(parent.reload.messages.where(role: "user").last.content).to include("(It said nothing.)")
  end

  it "isn't sent to an archived parent" do
    turn
    parent.update!(archived_at: Time.current)
    expect(deliver).to be_nil
  end

  it "is sent when I stop an agent that's waiting on my approval" do
    turn
    child.update!(status: "waiting")
    child.stop!
    expect(parent.messages.last.content).to include("`route-audit` (qwen3.6:35b) finished its turn.")
  end
end
