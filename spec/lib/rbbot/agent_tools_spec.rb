require "rails_helper"

# spawn_agent, message_agent, list_agents, list_models and message_parent
# (see doc/ongoing/sub-agents/index.html), called as the model calls them
RSpec.describe "Rbbot's agent tools" do
  include ActiveJob::TestHelper

  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:project) { hosts(:local).projects.create!(key: "app", directory:) }
  let(:ollama) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:claude) { ModelServer.new(name: "Claude", kind: "claude", config_dir: "~/.config/claude").tap { it.save!(validate: false) } }
  let(:qwen) { ollama.llm_models.create!(model_id: "qwen3.6:35b", enabled: true, context_length: 262_144) }
  let(:opus) { claude.llm_models.create!(model_id: "opus", name: "Opus 5.5", enabled: true, context_length: 1_000_000) }
  let(:sonnet) { claude.llm_models.create!(model_id: "sonnet", name: "Sonnet 5.5", enabled: true) }
  let(:parent) { project.chats.create!(llm_model: opus, effort: "max", title: "Migrate the billing service") }
  let(:context) { context_for(parent) }

  after { FileUtils.rm_rf(directory) }

  def context_for(chat)
    Rbbot::Context.new(host: hosts(:local), directory:, chat:).tap do
      allow(it).to receive(:skills).and_return(Rbbot::SkillCatalog.new({}, server: {}))
    end
  end

  def call(name, arguments, in_context: context) = Rbbot::Tools.call(name, arguments, in_context)

  def spawn(arguments = {}) = call("spawn_agent", {"task" => "Audit the routes for ones nothing links to"}.merge(arguments))

  describe "which chats have them" do
    it "gives a chat the parent's tools, and its agents message_parent instead" do
      child = project.chats.create!(llm_model: qwen, parent:, title: "Audit")
      parent_tools = Rbbot::Tools.available(context).map(&:name)
      child_tools = Rbbot::Tools.available(context_for(child)).map(&:name)

      expect(parent_tools).to include("spawn_agent", "message_agent", "list_agents", "list_models")
      expect(parent_tools).not_to include("message_parent")
      expect(child_tools).to include("message_parent")
      expect(child_tools).not_to include("spawn_agent", "message_agent", "list_agents", "list_models")
    end

    it "keeps them out of a context without a chat" do
      expect(Rbbot::Tools.available(Rbbot::Context.new(host: hosts(:local), directory:)).map(&:name)).not_to include("spawn_agent", "message_parent")
    end
  end

  describe "spawn_agent" do
    it "starts a child chat on the parent's model and effort, with the task as the parent's message, and says so" do
      result = nil
      expect { result = spawn }.to have_enqueued_job(ChatReplyJob)
      child = parent.children.sole

      expect(child).to have_attributes(project:, llm_model: opus, effort: "max", auto_run: false, status: "generating",
        title: "Audit the routes for ones nothing links to", turn_origin: "parent")
      message = child.messages.sole
      expect(message.origin).to eq("parent")
      expect(message.content).to eq("#{Chat::SENT_BY_OVERBEE} From the model in chat `#{parent.slug}` (Opus 5.5):\n\nAudit the routes for ones nothing links to")
      expect(result).to eq("Started `#{child.slug}` on Opus 5.5, effort max (yours). Its report will arrive as a message.")
    end

    it "takes another model, effort and title, and records the call that started it" do
      context.tool_call_id = 77
      result = spawn("model" => sonnet.slug, "effort" => "low", "title" => "Route audit")
      child = parent.children.sole
      expect(child).to have_attributes(llm_model: sonnet, effort: "low", title: "Route audit", title_custom: true, spawned_by_tool_call_id: 77)
      expect(result).to eq("Started `route-audit` on Sonnet 5.5, effort low. Its report will arrive as a message.")
    end

    it "says nothing of effort for a model that doesn't take one, and refuses one given" do
      expect(spawn("model" => qwen.slug)).to eq("Started `#{parent.children.sole.slug}` on #{qwen.display_name}. Its report will arrive as a message.")
      expect(spawn("model" => qwen.slug, "effort" => "high")).to eq("Error: #{qwen.display_name} takes no effort. list_models lists the options each model takes.")
    end

    it "refuses a model that can't be picked, or an effort that isn't one" do
      qwen.update!(enabled: false)
      expect(spawn("model" => qwen.slug)).to eq("Error: there's no model `#{qwen.slug}` to pick. list_models lists them.")
      expect(spawn("effort" => "ultra")).to eq("Error: the effort must be one of low, medium, high, xhigh, max.")
      expect(parent.children).to be_empty
    end

    it "gives the agent Auto only if the parent has it" do
      expect(spawn("auto_run" => true)).to eq("Error: its scripts can only run without my approval if yours do, and yours wait for it.")
      parent.update!(auto_run: true)
      spawn
      spawn("auto_run" => false)
      expect(parent.children.map(&:auto_run?)).to eq([true, false])
    end

    it "gives the agent the parent's connectors, or some of them, but none it lacks" do
      monday = Connector.create!(name: "monday", url: "https://mcp.monday.test/mcp", status: "connected")
      github = Connector.create!(name: "github", url: "https://mcp.github.test/mcp", status: "connected")
      project.update!(connector_ids: [monday.id, github.id])
      parent.update!(connector_ids: [monday.id])

      expect(spawn("connectors" => ["github"])).to eq("Error: you don't have github, so it can't either. Yours are: monday.")
      spawn
      spawn("connectors" => [])
      expect(parent.children.map(&:connector_ids)).to eq([[monday.id], []])
    end

    it "keeps to the limit of agents working at once" do
      Setting.agent_limit = 2
      2.times { spawn }
      expect(spawn).to eq("Error: 2 of your agents are working, which is as many as you can have at once. Wait for a report.")
      parent.children.first.update!(status: "idle")
      expect(spawn).to start_with("Started")
    end
  end

  describe "message_agent" do
    let!(:child) { project.chats.create!(llm_model: qwen, parent:, title: "Route audit", status: "idle", turn_origin: "me") }

    it "starts an idle agent's turn with the parent's message, which it reports, and answers its question" do
      child.update!(awaiting_parent: true)
      result = nil
      expect { result = call("message_agent", {"agent" => "route-audit", "message" => "Skip the admin routes"}) }.to have_enqueued_job(ChatReplyJob)
      expect(result).to eq("Sent: `route-audit` is working on it.")
      expect(child.reload).to have_attributes(status: "generating", turn_origin: "parent", awaiting_parent: false)
      expect(child.messages.last).to have_attributes(origin: "parent", content: end_with("Skip the admin routes"))
    end

    it "carries on an agent that failed" do
      child.update!(status: "failed", error: "The server went away")
      call("message_agent", {"agent" => "route-audit", "message" => "Try again"})
      expect(child.reload.status).to eq("generating")
    end

    it "queues it for a working agent, after the step it's on" do
      child.update!(status: "generating")
      expect(call("message_agent", {"agent" => "`route-audit`", "message" => "Skip the admin routes"})).to eq("Sent: `route-audit` takes it after the step it's on.")
      expect(child.queued_messages.sole).to have_attributes(origin: "parent")
    end

    it "stops one" do
      child.update!(status: "generating")
      allow(ChatReply).to receive(:stop).with(child.id).and_return(true)
      expect(call("message_agent", {"agent" => child.id.to_s, "stop" => true})).to eq("Stopped `route-audit`.")
      expect(call("message_agent", {"agent" => "route-audit", "stop" => true, "message" => "x"})).to eq("Stopped `route-audit`.")
    end

    it "only reaches the chat's own agents" do
      other = project.chats.create!(llm_model: qwen, title: "Someone else's")
      expect(call("message_agent", {"agent" => other.slug, "message" => "Hi"})).to eq("Error: you have no agent `#{other.slug}`. Yours are: `route-audit`.")
    end
  end

  describe "list_agents" do
    it "lists each agent, with what it's doing, what it said last, or what it asked" do
      project.chats.create!(llm_model: sonnet, effort: "low", parent:, title: "Route audit", status: "generating")
      done = project.chats.create!(llm_model: qwen, parent:, title: "Bump the gems", status: "idle")
      done.messages.create!(role: "assistant", content: "Bumped rails to 8.1.2.\n\nAll specs pass.")
      asking = project.chats.create!(llm_model: qwen, parent:, title: "Changelog", awaiting_parent: true)
      asked = asking.messages.create!(role: "assistant", content: "")
      asked.tool_calls.create!(name: "message_parent", arguments: {"message" => "Which release is this?", "question" => true}, call_id: "c1")
      project.chats.create!(llm_model: qwen, parent:, title: "Old", archived_at: Time.current)

      expect(call("list_agents", {})).to eq(<<~TEXT.strip)
        - `route-audit`: Route audit (Sonnet 5.5, effort low). Working.
        - `bump-the-gems`: Bump the gems (#{qwen.display_name}). Idle. Said last: Bumped rails to 8.1.2. All specs pass.
        - `changelog`: Changelog (#{qwen.display_name}). Asked you: Which release is this?
        (1 more archived.)
      TEXT
    end

    it "says when there are none" do
      expect(call("list_agents", {})).to eq("You have no agents.")
    end
  end

  describe "list_models" do
    it "lists the models to pick, by server, with their options, the parent's and the default marked" do
      qwen.update!(input_price: 0.2, output_price: 0.8)
      sonnet.update!(default_model: true)
      expect(call("list_models", {})).to eq(<<~TEXT.strip)
        Claude:
        - #{opus.slug}: Opus 5.5 · 1M context · effort: low|medium|high|xhigh|max (you)
        - #{sonnet.slug}: Sonnet 5.5 · effort: low|medium|high|xhigh|max (default)

        frix:
        - #{qwen.slug}: #{qwen.display_name} · 256k context · #{LlmModel.short_price(0.2)}/#{LlmModel.short_price(0.8)} per M tokens
      TEXT
    end
  end

  describe "message_parent" do
    let(:child) { project.chats.create!(llm_model: qwen, parent:, title: "Route audit", status: "generating", turn_origin: "parent") }
    let(:child_context) { context_for(child) }

    it "asks the parent a question, waking it, and marks the agent as asking" do
      parent.update!(status: "idle")
      result = nil
      expect { result = call("message_parent", {"message" => "Admin routes too?", "question" => true}, in_context: child_context) }
        .to have_enqueued_job(ChatReplyJob).with(parent.id)
      expect(result).to eq("Asked. End your turn now: the answer will come as a message.")
      expect(child.reload.awaiting_parent?).to be(true)
      expect(parent.messages.last.content).to eq("#{Chat::SENT_BY_OVERBEE} Your agent `route-audit` asks:\n\nAdmin routes too?")
      expect(parent.reload.turn_origin).to be_nil
    end

    it "tells the parent something, into its queue while it's replying" do
      parent.update!(status: "generating")
      expect(call("message_parent", {"message" => "Carl says to use the v2 API"}, in_context: child_context)).to eq("Sent.")
      expect(parent.queued_messages.sole.content).to end_with("Your agent `route-audit` says:\n\nCarl says to use the v2 API")
      expect(child.reload.awaiting_parent?).to be(false)
    end

    it "can't reach an archived parent" do
      parent.update!(archived_at: Time.current)
      expect(call("message_parent", {"message" => "Hello"}, in_context: child_context)).to eq("Error: the chat that started you is archived.")
    end
  end

  describe "the agent's instructions" do
    it "tell an agent whose it is, and where its replies go" do
      child = project.chats.create!(llm_model: qwen, parent:, title: "Route audit")
      prompt = Rbbot::SystemPrompt.new(context_for(child)).instructions
      expect(prompt).to include("## You're an agent", "The model in chat `#{parent.slug}` started you.", "message_parent reaches it.")
      expect(Rbbot::SystemPrompt.new(context).instructions).not_to include("You're an agent")
    end
  end
end
