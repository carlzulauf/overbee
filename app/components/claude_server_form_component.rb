# A button opening a popover with the form that adds a Claude server, or edits
# one: a name and the config directory claude keeps its login in, rather than
# a URL and key. A form sent back because claude isn't signed in there opens
# itself again, with the command that signs it in.
class ClaudeServerFormComponent < ApplicationComponent
  def initialize(server:, open: false)
    @server, @open = server, open
  end

  def id
    editing? ? "edit-model-server" : "new-claude-server"
  end

  def editing?
    @server.persisted?
  end

  def url
    editing? ? model_server_path(@server) : model_servers_path
  end

  # The command's shown only once claude has been asked, and said no
  def signed_out?
    @open && @server.signed_out?
  end
end
