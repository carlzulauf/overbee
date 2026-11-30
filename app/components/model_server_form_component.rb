# A button opening a popover with the form that adds an Ollama or other
# OpenAI-compatible server, or edits any server. A saved key is never shown:
# left blank, it's kept. A form sent back with errors opens itself again,
# with what was typed and why it failed. OpenRouter is added by its own form
# (OpenRouterFormComponent), though a URL of its is still detected, and an
# OpenRouter server's kind can't be changed. A Claude server has a form of
# its own too (ClaudeServerFormComponent), having no URL.
class ModelServerFormComponent < ApplicationComponent
  KIND_CHOICES = [["Detect", ""], *ModelServer::KINDS.except("openrouter", "claude").invert]

  def initialize(server:, open: false)
    @server, @open = server, open
  end

  def id
    @server.persisted? ? "edit-model-server" : "new-model-server"
  end

  def editing?
    @server.persisted?
  end

  def kind_choice?
    !@server.openrouter? || !editing?
  end

  def url
    editing? ? model_server_path(@server) : model_servers_path
  end

  def key_placeholder
    if editing? && @server.api_key_in_database.present? then "Unchanged"
    else "optional"
    end
  end
end
