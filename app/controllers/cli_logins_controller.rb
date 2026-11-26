# Signing the rbbot CLI in, as a device flow (see CliLogin): the CLI starts
# a login and polls for its token, as JSON, signed out and with no CSRF
# token, since neither reads a cookie; I open the login's page, signed in,
# and approve it.
class CliLoginsController < ApplicationController
  CLI_ACTIONS = %i(create token)

  skip_before_action :require_sign_in!, :recheck_if_due!, only: CLI_ACTIONS
  skip_forgery_protection only: CLI_ACTIONS
  rate_limit to: 10, within: 1.minute, only: :create, with: -> { render json: { error: "Too many sign-ins at once. Wait a minute." }, status: :too_many_requests }
  layout "plain"

  def create
    login, secret = CliLogin.start!(params[:machine].presence || "unknown")
    render json: { code: login.code, secret: secret, url: cli_login_url(login.code), interval: CliLogin::INTERVAL, expires_in: CliLogin::TTL.to_i },
      status: :created
  end

  def token
    case (result = CliLogin.redeem(params[:secret]))
    when :pending then render json: { status: "pending" }, status: :accepted
    when :expired then render json: { error: "The sign-in expired, or was used already. Run rbbot --login again." }, status: :gone
    else render json: { token: result }
    end
  end

  # The machine approved comes in the flash, since the CLI's next poll may
  # have used the login up, and deleted it, by the time the page loads
  def show
    @login = CliLogin.find_code(params[:code])
    @approved_machine = flash[:cli_login_approved] || (@login.machine if @login&.approved?)
  end

  # Redirects, since Turbo won't show a form's response that doesn't
  def approve
    login = CliLogin.find_code(params[:code]) or return render(:show, status: :not_found)
    login.approve!(current_user) unless login.approved?
    log_activity("approve cli", machine: login.machine)
    redirect_to cli_login_path(login.code), flash: { cli_login_approved: login.machine }, status: :see_other
  end
end
