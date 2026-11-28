# Signs the rbbot CLI out on one of my machines, which Settings lists
class CliTokensController < ApplicationController
  def destroy
    token = current_user.cli_tokens.find_by(id: params[:id]) or return head(:not_found)
    token.destroy!
    log_activity("revoke cli", machine: token.machine)
    redirect_to settings_url(anchor: "cli-sign-ins"), notice: "Signed rbbot out on #{token.machine}", status: :see_other
  end
end
