# The Models page's left column: every model server, with the chosen one
# marked, and the buttons that add one: Ollama or another OpenAI-compatible
# server, OpenRouter, whose form asks only for its key, or a Claude
# subscription, whose asks for claude's config directory
class ModelServerListComponent < ViewComponent::Base
  def initialize(servers:, current:, new_server: ModelServer.new)
    @servers, @current, @new_server = servers, current, new_server
  end

  def call
    tag.section(class: "rounded-box bg-base-100 p-2 shadow-sm", aria: { label: "Servers" }) do
      safe_join([
        tag.h2("Servers", class: "menu-title"),
        servers,
        tag.div(class: "flex flex-wrap gap-2 p-2") do
          safe_join([
            render(ModelServerFormComponent.new(server: generic_server, open: generic_server.errors.any?)),
            render(OpenRouterFormComponent.new(server: openrouter_server, open: openrouter_server.errors.any?)),
            render(ClaudeServerFormComponent.new(server: claude_server, open: claude_server.errors.any?)),
          ])
        end,
      ])
    end
  end

  private

  # A form sent back with errors is the one that opens again
  def generic_server
    (@new_server.openrouter? || @new_server.claude?) ? ModelServer.new : @new_server
  end

  def openrouter_server
    @new_server.openrouter? ? @new_server : ModelServer.new(kind: "openrouter", base_url: ModelServer::OPENROUTER_URL)
  end

  def claude_server
    @new_server.claude? ? @new_server : ModelServer.new(kind: "claude")
  end

  def servers
    if @servers.none?
      return tag.p("None yet. Add one, like Ollama's at http://host:11434/v1.", class: "px-4 py-2 text-sm opacity-60")
    end
    tag.ul(class: "menu w-full") do
      safe_join(@servers.map { |server| render ModelServerItemComponent.new(server: server, current: server == @current) })
    end
  end
end
