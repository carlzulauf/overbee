# A project on a host: its page, which is rbbot's home, and the way to its
# terminal. Opening either counts as an access.
class ProjectsController < ApplicationController
  before_action :find_project

  def show
    @project.touch_access!
    @app_header = { logo: :rbbot, title: "rbbot" }
  end

  # The project's session's terminal, starting it first when it isn't
  # running. tproj runs inside the terminal, as it ends by attaching, so the
  # terminal page asks for that once, through the ?launch param. A project
  # that isn't tproj's gets a session of its name in its directory again.
  def terminal
    if @project.active?
      url = host_session_url(@host, @project.session.name)
    elsif @project.launchable?
      log_activity("launch", host: @host.name, project: @project.tproj.launch_name)
      url = host_session_url(@host, @project.tproj.session, launch: @project.tproj.launch_name)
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

  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or
      redirect_to(root_url, alert: "There's no project #{params[:key]} on #{@host.name}")
  end
end
