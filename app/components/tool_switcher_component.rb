# The way between a project's tools, the same everywhere: its landing page,
# rbbot, Terminal and Editor as a small pill of icons, named on hover, with the page's own
# tool active. A project that can't have a terminal, or no editor package,
# leaves that one out. The machines' list adds Kill, for an active project,
# which submits the form kill_form names.
class ToolSwitcherComponent < ApplicationComponent
  include ToolIcons

  def initialize(host:, project:, current: nil, kill_form: nil)
    @host, @project, @current, @kill_form = host, project, current, kill_form
  end

  # A tool's own pill isn't there in the desktop app, whose tab strip has
  # the same buttons above it. The dashboard's rows keep theirs.
  def render?
    @project.present? && !(@current && helpers.desktop?)
  end

  def tools
    [
      [:home, "Project", host_project_path(@host, @project)],
      [:rbbot, "rbbot", new_host_project_chat_path(@host, @project)],
      ([:terminal, "Terminal", new_host_project_terminal_path(@host, @project)] if @project.terminal?),
      ([:editor, "Editor", host_project_editor_path(@host, @project)] if Editor.available?)
    ].compact
  end

  def link(tool, name, path)
    current = tool == @current
    link_to tool_icon(tool), path, title: name, aria: {label: name, current: ("page" if current)},
      class: [PickerComponent::PILL_BUTTON, current ? "btn-primary" : "btn-soft"], data: {turbo: false}
  end

  def kill
    return unless @kill_form && @project.active?
    tag.button(tool_icon(:kill), type: "submit", form: @kill_form, title: "Kill", aria: {label: "Kill"},
      class: "#{PickerComponent::PILL_BUTTON} btn-soft btn-error")
  end
end
