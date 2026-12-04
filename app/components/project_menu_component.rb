# The cog at the end of a project page's header, and its menu, as the
# account menu is: Kill, for the project's tmux session, while it has one,
# and Add a widget, which opens WidgetPickerComponent
class ProjectMenuComponent < ApplicationComponent
  ID = "project-menu"
  KILL_FORM = "project-kill"

  def initialize(project:)
    @project = project
    @host = project.host
  end

  def item(icon_name, label)
    icon(icon_name, class: "size-4 shrink-0") + tag.span(label, class: "flex-1 text-center")
  end
end
