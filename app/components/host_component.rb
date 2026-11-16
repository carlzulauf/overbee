# One host's turbo frame on the dashboard: the projects it lists, and the rest
# of its inactive ones folded away below
class HostComponent < ViewComponent::Base
  include Turbo::FramesHelper

  def initialize(status:)
    @status = status
    @host = status.host
  end

  def listed
    @listed ||= @status.projects.listed
  end

  def unlisted
    @unlisted ||= @status.projects.unlisted
  end

  def windows(project)
    @status.windows[project.session.name] if project.active?
  end
end
