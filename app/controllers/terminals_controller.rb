# A tmux session on a host: its terminal page and the socket behind it
class TerminalsController < ApplicationController
  before_action :find_host
  layout "terminal", only: :show

  def show
    @session = params[:name]
    @launch = params[:launch].presence
    unless @launch || @host.tmux.exists?(@session)
      # ?ended is the terminal page's own, once its session has closed
      alert = params[:ended] ? "This session has ended." : "#{@session} isn't running on #{@host.name}"
      redirect_to root_url, alert: alert
    end
  end

  def create
    name = params[:session_name].to_s.strip
    if name.match?(Tmux::NAME) && !@host.tmux.exists?(name) && @host.tmux.create(name, directory: params[:directory])
      log_activity("create", host: @host.name, session: name)
      redirect_to host_session_url(@host, name), status: :see_other
    else
      redirect_to root_url, alert: "Couldn't create #{name.inspect} on #{@host.name}. Names use letters, numbers, - and _, and must be new.", status: :see_other
    end
  end

  # tproj runs inside the terminal, as it ends by attaching. The terminal page
  # asks for that once, through the ?launch param.
  def launch
    project = @host.project(params[:name])
    if project&.launchable?
      log_activity("launch", host: @host.name, project: project.launch_name)
      redirect_to host_session_url(@host, project.session, launch: project.launch_name), status: :see_other
    else
      redirect_to root_url, alert: "#{params[:name]} can't be launched on #{@host.name}", status: :see_other
    end
  end

  def destroy
    @host.tmux.kill(params[:name])
    log_activity("kill", host: @host.name, session: params[:name])
    redirect_to root_url, status: :see_other
  end

  def capture
    text = @host.tmux.capture(params[:name])
    text ? render(plain: text) : head(:not_found)
  end

  def socket
    return head(:upgrade_required) unless WebSocket::Driver.websocket?(request.env)
    return head(:forbidden) unless same_origin?

    command = socket_command
    return head(:not_found) unless command

    log_activity("attach", host: @host.name, session: params[:name])
    TerminalConnection.start(request.env, host: @host, session: params[:name], command: command, cols: params[:cols], rows: params[:rows])
    # Puma has handed over the socket, and ignores whatever's returned
    head :ok
  end

  private

  def find_host
    @host = Host.enabled.find_by(name: params[:host_name]) or head(:not_found)
  end

  def socket_command
    if params[:launch].present? && !@host.tmux.exists?(params[:name])
      return unless @host.project(params[:launch])&.launchable?
      @host.launch_command(params[:launch])
    elsif @host.tmux.exists?(params[:name])
      @host.attach_command(params[:name])
    end
  end

  # Rails' CSRF protection doesn't cover a raw socket, and browsers attach the
  # cookie to it whichever page opens it. Without this, a page on any other
  # *.mrks.io app could open a shell with my session. Host is the raw header,
  # as seen on both of overbee's URLs, so no configuration is needed.
  def same_origin?
    origin = URI(request.origin.to_s)
    expected = origin.port == origin.default_port ? origin.host : "#{origin.host}:#{origin.port}"
    origin.host.present? && expected == request.get_header("HTTP_HOST")
  rescue URI::InvalidURIError
    false
  end
end
