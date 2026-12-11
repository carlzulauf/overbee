# The header at the top of a project's landing page and its attachments'
# pages: whether it's running, its name, host and directory, and its tools
# (ToolSwitcherComponent), with current the page's own, if it has one.
# link makes the name lead back to the project's landing page. The menu
# slot goes at the end, the landing page's cog.
class ProjectHeaderComponent < ApplicationComponent
  renders_one :menu

  def initialize(project:, current: nil, link: false)
    @project, @current, @link = project, current, link
    @host = project.host
  end

  def name
    text = @project.name
    @link ? link_to(text, host_project_path(@host, @project), class: "link link-hover") : text
  end
end
