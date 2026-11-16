# Whether rbbot's chats show their tool calls, kept in a long-term cookie as
# the theme is. Shown is the default, so only hidden is kept. The chat page
# hides them itself as the toggle changes, and gets nothing back.
class ChatToolsController < ApplicationController
  def update
    if params[:id] == "hidden"
      cookies.permanent[:overbee_chat_tools] = { value: "hidden", same_site: :lax }
    else
      cookies.delete(:overbee_chat_tools)
    end
    respond_to do |format|
      format.turbo_stream { render turbo_stream: "" }
      format.html { redirect_back fallback_location: root_url, status: :see_other }
    end
  end
end
