# The desktop app's tab strip (desktop/), a page of its own above its tabs,
# which the app fills in with them (desktop_tabs_controller.js), and the list
# of its downloads, under the strip's button, which it fills in with those
# (desktop_downloads_controller.js)
class DesktopController < ApplicationController
  helper ToolIcons

  skip_before_action :require_sign_in!, :recheck_if_due!, only: :signed_out

  def tabs
    render layout: "plain"
  end

  def downloads
    render layout: "plain"
  end

  # The strip while signed out: no tabs, as a tab signs in below it, but still
  # the window's title bar, with its ×
  def signed_out
    return redirect_to desktop_tabs_url if signed_in? || Overbee.open?
    render layout: "plain"
  end

  private

  # Signed out, the strip goes to its own page, not the sign-in page, and
  # signing in in a tab goes back to that tab's page, not the strip's
  def signed_out_url = desktop_signed_out_url

  def remember_page
  end
end
