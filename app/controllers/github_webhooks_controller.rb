# GitHub's webhook for this repo, which tells overbee of every push: one to
# main, made by hand or by a pull request merging, deploys production
# (GithubDeploy). It's let in by the webhook's secret, which GitHub signs
# the body with, and nothing else, so there's no session, cookie or CSRF
# token.
#
# GitHub sends a ping as the webhook's made, which is answered, and any
# other event, or a push to another branch, is let be.
class GithubWebhooksController < ActionController::API
  before_action :require_enabled!
  before_action :verify_signature!

  def create
    case request.headers["X-GitHub-Event"]
    when "ping"
      render json: {message: "pong"}
    when "push"
      push
    else
      head :no_content
    end
  end

  private

  def push
    payload = JSON.parse(request.raw_post)
    return head(:no_content) unless GithubDeploy.deploys?(payload)

    unit = GithubDeploy.new(sha: payload["after"]).start!
    Rails.logger.info "[overbee] github push to main (#{payload["after"]}, delivery #{request.headers["X-GitHub-Delivery"]}) deploying as #{unit}"
    render json: {deploying: unit}, status: :accepted
  rescue JSON::ParserError
    render json: {error: "The body isn't JSON. Send it as application/json."}, status: :bad_request
  rescue GithubDeploy::Error => e
    Rails.logger.error "[overbee] github push to main didn't deploy: #{e.message}"
    render json: {error: e.message}, status: :internal_server_error
  end

  def require_enabled!
    head :not_found unless GithubDeploy.enabled?
  end

  def verify_signature!
    return if GithubDeploy.signed?(request.raw_post, request.headers["X-Hub-Signature-256"])
    render json: {error: "That isn't signed with this webhook's secret."}, status: :unauthorized
  end
end
