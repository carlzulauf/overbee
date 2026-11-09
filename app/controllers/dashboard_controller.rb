class DashboardController < ApplicationController
  HostStatus = Data.define(:host, :sessions, :windows, :projects) do
    def online? = !sessions.nil?
  end

  def show
    # in parallel, so a slow machine costs one timeout rather than one each
    @hosts = Host.all.map { |host| Thread.new { status_for(host) } }.map(&:value)
    render partial: "hosts", locals: { hosts: @hosts } if turbo_frame_request?
  end

  private

  def status_for(host)
    sessions = host.tmux.sessions
    return HostStatus.new(host, nil, [], []) if sessions.nil?
    HostStatus.new(host, sessions, host.tmux.windows.group_by(&:session), host.projects)
  end
end
