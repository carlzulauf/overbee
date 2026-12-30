# In the account menu, below Sign out, only while overbee's behind main
# (DeployStatus): how far, and a small button to deploy, on one line, so
# it's deployed from any page. Empty otherwise, but there to be replaced.
class DeployMenuComponent < ApplicationComponent
  ID = "account-deploy-status"

  def initialize(status:)
    @status = status
  end

  def behind
    count = @status.behind
    count ? "#{helpers.pluralize(count, "commit")} behind" : "Behind main"
  end
end
