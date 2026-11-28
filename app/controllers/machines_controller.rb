# The machines overbee knows, each with its projects: the home page, and
# each machine's frame in it
class MachinesController < ApplicationController
  # projects is a HostProjects, or nil when the host can't be reached
  HostStatus = Data.define(:host, :projects, :windows) do
    def online? = !projects.nil?
  end

  def index
    Host.ensure_this_machine!
    @hosts = Host.ordered.to_a
  end

  # One machine's turbo frame, so a slow machine only delays its own section.
  # A disabled one isn't asked.
  def show
    host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    render HostComponent.new(status: status_for(host), project_action: current_project_action), layout: false
  end

  private

  def status_for(host)
    sessions = host.tmux.sessions
    return HostStatus.new(host, nil, {}) if sessions.nil?
    projects = HostProjects.new(host, sessions:, tproj: host.tproj_projects, records: host.projects.to_a)
    HostStatus.new(host, projects, host.tmux.windows.group_by(&:session))
  end
end
