# A button opening a popover with the form that adds an OpenRouter server,
# which asks only for its key, with its URL filled in. It's named
# OpenRouter, or OpenRouter 2 when that's taken, and renamed by editing it.
class OpenRouterFormComponent < ApplicationComponent
  def initialize(server:, open: false)
    @server, @open = server, open
  end

  def id
    "new-openrouter-server"
  end
end
