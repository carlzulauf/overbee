# The top of the terminal's menu: the ways to its session's project's editor
# and rbbot, the project page. A session overbee can't place in a project,
# which shouldn't happen, has neither.
class TerminalLinksComponent < ViewComponent::Base
  ICON = AppHeaderComponent.logo("rbbot-icon.svg", "size-5")

  def initialize(host:, project:)
    @host, @project = host, project
  end

  def render?
    @project.present?
  end
end
