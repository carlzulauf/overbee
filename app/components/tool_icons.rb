# The icons of a project's tools, as their pills show them: in
# ToolSwitcherComponent and ToolPickerComponent, and the desktop app's tabs
module ToolIcons
  ICONS = {home: :project, rbbot: :rbbot, terminal: :command_line, editor: :code_bracket, kill: :x_circle}.freeze

  private

  def tool_icon(tool) = Icons.svg(ICONS.fetch(tool.to_sym))
end
