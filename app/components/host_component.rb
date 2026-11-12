# One host's turbo frame on the dashboard: its sessions, and the projects it can launch
class HostComponent < ViewComponent::Base
  include Turbo::FramesHelper

  def initialize(status:)
    @status = status
    @host = status.host
  end

  def projects
    @status.projects.sort_by { |project| project.launchable? ? 0 : 1 }
  end
end
