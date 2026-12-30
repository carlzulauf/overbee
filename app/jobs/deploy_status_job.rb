# Fetches main once GitHub says it's moved, so DeployStatus can count how
# far behind it what's running is, then shows that on every page
class DeployStatusJob < ApplicationJob
  def perform
    unless DeployStatus.git("fetch", "--quiet", "origin", "main")
      Rails.logger.warn "[overbee] couldn't fetch main, so how far behind it overbee is isn't known"
    end
    DeployStatus.broadcast
  end
end
