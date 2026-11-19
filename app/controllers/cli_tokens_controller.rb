# The machines the rbbot CLI is signed in on as me, each of which can be
# signed out
class CliTokensController < ApplicationController
  def index
    @tokens = current_user.cli_tokens.recent
  end

  def destroy
    token = current_user.cli_tokens.find_by(id: params[:id]) or return head(:not_found)
    token.destroy!
    log_activity("revoke cli", machine: token.machine)
    redirect_to cli_tokens_url, notice: "Signed rbbot out on #{token.machine}", status: :see_other
  end
end
