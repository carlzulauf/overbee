# The Models page's left column: every model server, with the chosen one
# marked, and the button that adds one
class ModelServerListComponent < ViewComponent::Base
  def initialize(servers:, current:, new_server: ModelServer.new)
    @servers, @current, @new_server = servers, current, new_server
  end

  def call
    tag.section(class: "rounded-box bg-base-100 p-2 shadow-sm", aria: { label: "Servers" }) do
      safe_join([
        tag.h2("Servers", class: "menu-title"),
        servers,
        tag.div(class: "p-2") { render ModelServerFormComponent.new(server: @new_server, open: @new_server.errors.any?) },
      ])
    end
  end

  private

  def servers
    if @servers.none?
      return tag.p("None yet. Add one, like Ollama's at http://host:11434/v1.", class: "px-4 py-2 text-sm opacity-60")
    end
    tag.ul(class: "menu w-full") do
      safe_join(@servers.map { |server| render ModelServerItemComponent.new(server: server, current: server == @current) })
    end
  end
end
