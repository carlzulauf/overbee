# A project on a host: its page, which is rbbot's home, and the way to its
# terminal. Opening either counts as an access.
class ProjectsController < ApplicationController
  before_action :find_project

  def show
    @project.touch_access!
    @app_header = {logo: :rbbot, title: "rbbot", href: host_project_rbbot_path(@host, @project)}
  end

  # The project's session's terminal, starting it first when it isn't
  # running. tproj runs inside the terminal, as it ends by attaching, so the
  # terminal page asks for that once, through the ?launch param. A project
  # that isn't tproj's gets a session of its name in its directory again,
  # though not for a link on another site, since this is a GET: that goes to
  # the project's page, whose Terminal button starts it.
  def terminal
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

  private

  # Whether the browser says the request came from one of overbee's own
  # pages, or was typed or bookmarked. Other *.mrks.io apps are same-site,
  # not same-origin. A browser that doesn't say is trusted, as before.
  def from_our_pages?
    request.headers["Sec-Fetch-Site"].in?([nil, "same-origin", "none"])
  end

  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or
      redirect_to(root_url, alert: "There's no project #{params[:key]} on #{@host.name}")
  end
end
