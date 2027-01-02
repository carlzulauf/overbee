require "rails_helper"

# Agents (child chats) in the sidebar, their parent's spawn_agent calls and
# their own chat pages (see doc/ongoing/sub-agents/index.html)
RSpec.describe "Agents in the page", type: :component do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3.6:35b", name: "Qwen 3.6", enabled: true) }
  let(:parent) { project.chats.create!(llm_model: model, title: "Migrate billing") }

  def agent(title, **attributes) = project.chats.create!(llm_model: model, parent:, title:, **attributes)

  def item(chat, **options) = render_inline(ChatItemComponent.new(chat: chat.reload, **options)).at_css("li")

  describe ChatItemComponent do
    it "nests a parent's agents in its item, each its own item, with its model" do
      first = agent("Route audit")
      second = agent("Bump gems")
      agent("Old", archived_at: Time.current)

      found = item(parent, current: second)
      nested = found.css("ul[data-agents] > li")
      expect(nested.map { it["id"] }).to eq([ChatItemComponent.target(first), ChatItemComponent.target(second)])
      expect(nested.first.at_css("a").text.squish).to eq("Route audit Qwen 3.6")
      expect(nested.last.at_css("a")["class"]).to eq("menu-active")
    end

    it "sums up on the parent how many agents are working, and whether one waits for my approval" do
      agent("Route audit", status: "generating")
      expect(item(parent).at_css("a .badge-ghost").text).to eq("1↳")
      agent("Bump gems", status: "waiting")
      badges = item(parent).css("a > span > .badge").map(&:text)
      expect(badges).to eq(["?", "2↳"])
    end

    it "marks an agent asking its parent a question" do
      expect(item(agent("Route audit", awaiting_parent: true)).at_css("[aria-label='Asking its parent']").text).to eq("⇡")
    end

    it "says whose agent one is when it's not nested, as in the archive" do
      archived = agent("Route audit", archived_at: Time.current)
      expect(item(archived).at_css("a").text).to include("↳ Migrate billing")
      expect(item(agent("Bump gems")).at_css("a").text).not_to include("↳")
    end

    it "is replaced whole, with its agents, as an agent changes" do
      child = agent("Route audit")
      expect { child.update!(status: "generating") }
        .to have_broadcasted_to("#{project.to_gid_param}:chats").with(a_string_including(%(target="#{ChatItemComponent.target(parent)}"), "Route audit"))
    end
  end

  describe ToolCallComponent do
    it "links a spawn_agent call to the agent it started, with what it's doing" do
      message = parent.messages.create!(role: "assistant")
      tool_call = message.tool_calls.create!(call_id: "c1", name: "spawn_agent", arguments: {"task" => "Audit the routes", "title" => "Route audit"},
        status: "done", result: "Started `route-audit` on Qwen 3.6.")
      child = agent("Route audit", status: "generating", spawned_by_tool_call_id: tool_call.id)

      summary = render_inline(ToolCallComponent.new(tool_call:)).at_css("summary")
      expect(summary.text.squish).to eq("spawn_agent Route audit route-audit working")
      expect(summary.at_css("a")["href"]).to eq("/hosts/local/projects/app/chats/#{child.id}")

      child.update!(status: "idle", awaiting_parent: true)
      expect(render_inline(ToolCallComponent.new(tool_call: tool_call.reload)).at_css("[data-agent-state]").text).to eq("asking")
    end
  end
end
