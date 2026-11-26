# The desktop app's tab strip (desktop/), a page of its own above its tabs,
# which the app fills in with them (desktop_tabs_controller.js)
class DesktopController < ApplicationController
  helper ToolIcons

  def tabs
    render layout: "plain"
  end
end
