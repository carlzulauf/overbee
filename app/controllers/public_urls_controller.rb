# The address public share links start with (Setting.public_url), from the
# settings page's Sharing section, or forgotten when saved blank
class PublicUrlsController < ApplicationController
  def update
    Setting.public_url = params[:url]
    log_activity("set public url", url: Setting.public_url)
    message = Setting.public_url ? "Share links start with #{Setting.public_url}." : "Share links start with the address you're at."
    redirect_to settings_path(anchor: "sharing"), notice: message, status: :see_other
  rescue ArgumentError => e
    redirect_to settings_path(anchor: "sharing"), alert: "#{params[:url].to_s.strip} #{e.message}.", status: :see_other
  end
end
