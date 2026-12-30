# The Deploy button, on the settings page and in the account menu while
# overbee's behind main (DeployStatus): deploys main's latest, as
# bin/deploy does (GithubDeploy), which restarts overbee once it's built
class DeploysController < ApplicationController
  def create
    status = DeployStatus.current
    return redirect_back_or_to(settings_path, alert: "This overbee doesn't deploy itself.", status: :see_other) unless status.deployable?

    unit = GithubDeploy.new(sha: status.latest).start!
    DeployStatus.deploying!(status.latest)
    DeployStatus.broadcast
    Rails.logger.info "[overbee] deploying #{status.latest} as #{unit}, as #{current_user.display_name} asked"
    redirect_back_or_to settings_path, notice: "Deploying #{status.short(status.latest)}. overbee restarts once it's built.", status: :see_other
  rescue GithubDeploy::Error => e
    redirect_back_or_to settings_path, alert: e.message, status: :see_other
  end
end
