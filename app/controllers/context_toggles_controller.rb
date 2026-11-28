# Turns a skill, extension or tool on or off for rbbot's chats, from the
# settings page's Context section (see ContextToggle). The toggle shows
# the change itself, so this gets nothing back.
class ContextTogglesController < ApplicationController
  def update
    kind = params[:kind].to_s
    return head :unprocessable_content unless ContextToggle::KINDS.include?(kind) && params[:name].present?
    ContextToggle.set(kind, params[:name].to_s, params[:enabled] == "1")
    respond_to do |format|
      format.turbo_stream { render turbo_stream: "" }
      format.html { redirect_to settings_path(anchor: "context"), status: :see_other }
    end
  end
end
