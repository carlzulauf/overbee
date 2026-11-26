# The way between a project's tools, the same everywhere: rbbot, Terminal
# and Editor as a small pill of icons, named on hover, with the page's own
# tool active. A project that can't have a terminal, or no editor package,
# leaves that one out. The machines' list adds Kill, for an active project,
# which submits the form kill_form names.
class ToolSwitcherComponent < ViewComponent::Base
  PATHS = {
    terminal: "m6.75 7.5 3 2.25-3 2.25m4.5 0h3m-9 8.25h13.5A2.25 2.25 0 0 0 21 18V6a2.25 2.25 0 0 0-2.25-2.25H5.25A2.25 2.25 0 0 0 3 6v12a2.25 2.25 0 0 0 2.25 2.25Z",
    editor: "M17.25 6.75 22.5 12l-5.25 5.25m-10.5 0L1.5 12l5.25-5.25m7.5-3-4.5 16.5",
    kill: "m9.75 9.75 4.5 4.5m0-4.5-4.5 4.5M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z",
  }
  RBBOT_ICON = AppHeaderComponent.logo("rbbot-icon.svg", "size-4")
  BUTTON = "btn btn-xs join-item px-2"

  def initialize(host:, project:, current: nil, kill_form: nil)
    @host, @project, @current, @kill_form = host, project, current, kill_form
  end

  def render?
    @project.present?
  end

  def tools
    [
      [:rbbot, "rbbot", host_project_path(@host, @project)],
      ([:terminal, "Terminal", host_project_terminal_path(@host, @project)] if @project.terminal?),
      ([:editor, "Editor", host_project_editor_path(@host, @project)] if Editor.available?),
    ].compact
  end

  def link(tool, name, path)
    current = tool == @current
    link_to icon(tool), path, title: name, aria: { label: name, current: ("page" if current) },
      class: [BUTTON, current ? "btn-primary" : "btn-soft"], data: { turbo: false }
  end

  def kill
    return unless @kill_form && @project.active?
    tag.button(icon(:kill), type: "submit", form: @kill_form, title: "Kill", aria: { label: "Kill" },
      class: "#{BUTTON} btn-soft btn-error")
  end

  private

  def icon(tool)
    return RBBOT_ICON if tool == :rbbot
    tag.svg(tag.path(d: PATHS.fetch(tool)), class: "size-4", viewBox: "0 0 24 24", fill: "none", stroke: "currentColor",
      "stroke-width": "1.75", "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": "true")
  end
end
