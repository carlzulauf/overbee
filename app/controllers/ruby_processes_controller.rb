# A project's resident Ruby processes (see Rbbot::Resident): a chat's,
# which runs its scripts, or the project's own, for interactive work. Each
# has a REPL page, a terminal whose socket attaches Pry to the process,
# starting the process first if it isn't running, and can be ended.
class RubyProcessesController < ApplicationController
  before_action :find_project
  before_action :find_owner, except: :create
  layout "terminal", only: :show

  # The project's REPL, from its page
  def create
    @project.touch_access! unless @project.persisted?
    redirect_to host_project_ruby_process_url(@host, @project, Rbbot::Resident.name_for(project: @project)), status: :see_other
  end

  def show
    @back = @chat ? host_project_chat_path(@host, @project, @chat) : new_host_project_chat_path(@host, @project)
    @title = @chat ? "Ruby: #{@chat.title_or_default.truncate(40)}" : "Ruby: #{@project.name}"
  end

  def socket
    return head(:upgrade_required) unless WebSocket::Driver.websocket?(request.env)
    return head(:forbidden) unless same_origin?

    ready = Rbbot::Resident.ensure_running(@host, @project.directory, name: @name, chat: @chat, project: @project)
    return head(:service_unavailable) unless ready["type"] == "ready"
    RubyProcess.track!(host: @host, name: @name, info: ready["process"], chat: @chat, project: @project)

    log_activity("repl", host: @host.name, project: @project.key, process: @name)
    ReplConnection.start(request.env, host: @host, session: @name, command: Rbbot::Resident.attach_command(@host, @name),
      cols: params[:cols], rows: params[:rows])
    head :ok
  end

  def destroy
    Rbbot::Resident.shutdown(@host, @name)
    RubyProcess.running.where(host: @host, name: @name).find_each { |process| process.update!(status: "stopped") }
    log_activity("kill_ruby", host: @host.name, project: @project.key, process: @name)
    redirect_back_or_to new_host_project_chat_url(@host, @project), notice: "Ended the Ruby process", status: :see_other
  end

  private

  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or return head(:not_found)
  end

  # chat-29 is that chat's, project-7 the project's own
  def find_owner
    @name = params[:name].to_s
    kind, id = @name.split("-", 2)
    case kind
    when "chat" then @chat = @project.persisted? && @project.chats.find_by(id:)
    when "project" then @owned = @project.persisted? && @project.id.to_s == id
    end
    head(:not_found) unless @chat || @owned
  end
end
