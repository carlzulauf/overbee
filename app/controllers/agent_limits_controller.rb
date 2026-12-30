# How many agents a chat's model can have working at once (see
# Setting.agent_limit), from the settings page's Context section
class AgentLimitsController < ApplicationController
  def update
    limit = params[:id].to_i
    return head :unprocessable_content unless Setting::AGENT_LIMITS.include?(limit)
    Setting.agent_limit = limit
    log_activity("set agent limit", limit:)
    redirect_to settings_path(anchor: "agents"), status: :see_other
  end
end
