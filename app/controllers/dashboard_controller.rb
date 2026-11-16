class DashboardController < ApplicationController
  HostStatus = Data.define(:host, :sessions, :windows, :projects) do
    def online? = !sessions.nil?
  end

  def show
    @hosts = Host.ordered.to_a
  end

  # One host's turbo frame, so a slow machine only delays its own section.
  # A disabled one isn't asked.
  def host
    host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    render HostComponent.new(status: status_for(host)), layout: false
  end

  private

  def status_for(host)
    sessions = host.tmux.sessions
    return HostStatus.new(host, nil, [], []) if sessions.nil?
    HostStatus.new(host, sessions, host.tmux.windows.group_by(&:session), host.tproj_projects)
  end
end
