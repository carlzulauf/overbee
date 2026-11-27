# The icons of a project's tools, for ToolSwitcherComponent's pill and
# ToolPickerComponent's
module ToolIcons
  PATHS = {
    terminal: "m6.75 7.5 3 2.25-3 2.25m4.5 0h3m-9 8.25h13.5A2.25 2.25 0 0 0 21 18V6a2.25 2.25 0 0 0-2.25-2.25H5.25A2.25 2.25 0 0 0 3 6v12a2.25 2.25 0 0 0 2.25 2.25Z",
    editor: "M17.25 6.75 22.5 12l-5.25 5.25m-10.5 0L1.5 12l5.25-5.25m7.5-3-4.5 16.5",
    kill: "m9.75 9.75 4.5 4.5m0-4.5-4.5 4.5M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z"
  }
  RBBOT = AppHeaderComponent.logo("rbbot-icon.svg", "size-4")
  HOME = AppHeaderComponent.logo("project-icon.svg", "size-4")
  # Small buttons, joined into a pill by a join with the field radius full
  BUTTON = "btn btn-xs join-item px-2"
  PILL = "join shrink-0 [--radius-field:9999px]"

  private

  def tool_icon(tool)
    return RBBOT if tool.to_sym == :rbbot
    return HOME if tool.to_sym == :home
    tag.svg(tag.path(d: PATHS.fetch(tool.to_sym)), class: "size-4", viewBox: "0 0 24 24", fill: "none", stroke: "currentColor",
      "stroke-width": "1.75", "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": "true")
  end
end
