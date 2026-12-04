# A tmux session on a host: its terminal page and the socket behind it, and
# a project's new terminal, which starts its session and goes to it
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
      return
    end
    # For the menu's ways to its editor and rbbot
    @project = HostProjects.for(@host).for_session(@session)
  end

  # The project's session's terminal, starting it first when it isn't
  # running. tproj runs inside the terminal, as it ends by attaching, so the
  # terminal page asks for that once, through the ?launch param. A project
  # that isn't tproj's gets a session of its name in its directory again,
  # though not for a link on another site, since this is a GET: that goes to
  # the project's page, whose Terminal button starts it.
  def new
    @project = HostProjects.for(@host).find(params[:key]) or
      return redirect_to(root_url, alert: "There's no project #{params[:key]} on #{@host.name}")
    if @project.active?
      url = host_session_url(@host, @project.session.name)
    elsif @project.launchable?
      log_activity("launch", host: @host.name, project: @project.tproj.launch_name)
      url = host_session_url(@host, @project.tproj.session, launch: @project.tproj.launch_name)
    elsif @project.terminal? && !from_our_pages?
      return redirect_to(host_project_url(@host, @project))
    elsif @project.terminal? && @host.tmux.create(@project.key, directory: @project.directory)
      log_activity("create", host: @host.name, session: @project.key)
      url = host_session_url(@host, @project.key)
    else
      return redirect_to(root_url, alert: "#{@project.name} can't be started on #{@host.name}")
    end
    @project.touch_access!
    redirect_to url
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

  def destroy
    @host.tmux.kill(params[:name])
    log_activity("kill", host: @host.name, session: params[:name])
    # Back to the page it was killed from, as a project's, if it's overbee's own
    redirect_to url_from(params[:return_to]) || root_url, status: :see_other
  end

  # Where the terminal page goes once it's detached from a session still running
  def detached
    redirect_to root_url, notice: "Detached from #{params[:name]} on #{@host.name}"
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

  # Whether the browser says the request came from one of overbee's own
  # pages, or was typed or bookmarked. Other *.mrks.io apps are same-site,
  # not same-origin. A browser that doesn't say is trusted, as before.
  def from_our_pages?
    request.headers["Sec-Fetch-Site"].in?([nil, "same-origin", "none"])
  end

  def find_host
    @host = Host.enabled.find_by(name: params[:host_name]) or head(:not_found)
  end

  def socket_command
    if params[:launch].present? && !@host.tmux.exists?(params[:name])
      return unless @host.tproj_project(params[:launch])&.launchable?
      @host.launch_command(params[:launch])
    elsif @host.tmux.exists?(params[:name])
      @host.attach_command(params[:name])
    end
  end
end
