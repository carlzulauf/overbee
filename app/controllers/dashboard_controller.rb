class DashboardController < ApplicationController
  HostStatus = Data.define(:host, :sessions, :windows, :projects) do
    def online? = !sessions.nil?
  end

  def show
  end

  # One host's turbo frame, so a slow machine only delays its own section
  def host
    host = Host.find(params[:host_name]) or return head(:not_found)
    render partial: "host_frame", locals: { status: status_for(host) }
  end

  private

  def status_for(host)
    sessions = host.tmux.sessions
    return HostStatus.new(host, nil, [], []) if sessions.nil?
    HostStatus.new(host, sessions, host.tmux.windows.group_by(&:session), host.projects)
  end
end
