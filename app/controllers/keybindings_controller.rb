# Rebinding a keyboard shortcut on the settings page (see Keybindings), for
# the browser or the desktop app: a combo, an empty one to unbind it, or
# reset to go back to its default. Answers with both platforms' bindings.
class KeybindingsController < ApplicationController
  def update
    combo = params[:reset].present? ? nil : params[:combo].to_s
    current_user.update!(keybindings: current_user.shortcuts.set(params[:platform].to_s, params[:action_id].to_s, combo).overrides)
    render json: Keybindings::PLATFORMS.to_h { [it, current_user.shortcuts.for(it)] }
  rescue Keybindings::Invalid => error
    render json: { error: error.message }, status: :unprocessable_content
  end
end
