# My preferences, which move here from the account menu over time
class SettingsController < ApplicationController
  def show
    @tokens = current_user.cli_tokens.recent
    @context = ContextControl.new
    @trusted_media_hosts = TrustedMediaHost.order(:domain)
  end
end
