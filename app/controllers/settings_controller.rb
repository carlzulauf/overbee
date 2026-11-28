# My preferences, which move here from the account menu over time
class SettingsController < ApplicationController
  def show
    @tokens = current_user.cli_tokens.recent
    @context = ContextControl.new
  end
end
