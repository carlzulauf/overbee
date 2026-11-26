# Signing in and out through underbee
class SessionsController < ApplicationController
  skip_before_action :require_sign_in!, :recheck_if_due!, only: %i[new create failure status]
  layout "plain"

  def new
    redirect_to root_url if signed_in?
  end

  # Only underbee's global admins get in. Anyone else isn't given a session.
  def create
    auth = request.env["omniauth.auth"]
    return refuse(auth) unless auth.extra.raw_info["role"] == "admin"

    user = User.sign_in!(auth)
    return_to = session[:return_to].to_s
    start_session!(user, auth.credentials)
    log_activity("sign_in", ip: request.remote_ip)
    redirect_to(return_to.match?(%r{\A/(?![/\\])}) ? return_to : root_url)
  end

  def failure
    redirect_to sign_in_url, alert: "Sign in failed: #{params[:message].to_s.humanize}"
  end

  def destroy
    current_session.revoke!
    log_activity("sign_out")
    end_session!
    redirect_to sign_in_url, notice: "Signed out"
  end

  # Tells a terminal whose socket won't open whether signing in would help
  def status
    head(signed_in? ? :no_content : :unauthorized)
  end

  private

  def refuse(auth)
    Rails.logger.warn "[overbee] refused sign_in sub=#{auth.uid} role=#{auth.extra.raw_info["role"]}"
    redirect_to sign_in_url, alert: "Overbee is for underbee admins only."
  end
end
