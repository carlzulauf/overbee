# A button opening a popover with the form that adds a model server, or edits
# one. A saved key is never shown: left blank, it's kept. A form sent back
# with errors opens itself again, with what was typed and why it failed.
class ModelServerFormComponent < ViewComponent::Base
  KIND_CHOICES = [["Detect", ""], *ModelServer::KINDS.invert]

  def initialize(server:, open: false)
    @server, @open = server, open
  end

  def id
    @server.persisted? ? "edit-model-server" : "new-model-server"
  end

  def editing?
    @server.persisted?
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
