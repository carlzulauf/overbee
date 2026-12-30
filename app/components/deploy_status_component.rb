# The top of the settings page: whether overbee's running what's on main
# (DeployStatus), and, when it's behind, how far, with a button to deploy
# main's latest. Replaced as main moves or a deploy starts.
class DeployStatusComponent < ApplicationComponent
  ID = "deploy-status"

  def initialize(status:)
    @status = status
  end

  def commit_link(sha)
    link_to @status.short(sha), @status.commit_url(sha), class: "link font-mono", target: "_blank", rel: "noopener"
  end

  def headline
    return "Overbee is on the latest version" if @status.up_to_date?
    behind = @status.behind
    behind ? "Overbee is #{helpers.pluralize(behind, "commit")} behind main" : "Overbee is behind main"
  end
end
