# The REPL in a chat's Ruby process, for the CLI's /pry (see
# RbbotCli::Repl): the same WebSocket as the REPL page's (see
# RubyProcessesController), terminal bytes as binary frames and JSON
# control as text, signed in by the CLI's token, and starting the
# process first if it isn't running.
module Api
  class ReplsController < BaseController
    before_action :find_chat
    before_action :require_enabled_host!

    def show
      raise Error.new("This is a WebSocket.", :upgrade_required) unless WebSocket::Driver.websocket?(request.env)
      host = @chat.project.host
      name = Rbbot::Resident.name_for(chat: @chat)
      ready = Rbbot::Resident.ensure_running(host, @chat.project.directory, name:, chat: @chat)
      raise Error.new("The chat's Ruby process couldn't start: #{ready["message"]}", :service_unavailable) unless ready["type"] == "ready"
      RubyProcess.track!(host:, name:, info: ready["process"], chat: @chat)
      log_activity("repl", chat: @chat.slug, process: name)
      ReplConnection.start(request.env, host:, session: name, command: Rbbot::Resident.attach_command(host, name),
        cols: params[:cols], rows: params[:rows])
      # The socket's been handed over, and what's returned is ignored
      head :ok
    end
  end
end
