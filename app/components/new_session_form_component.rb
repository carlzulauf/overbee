# A button opening a popover with the form that starts a tmux session, on a
# host picked from a menu when there's more than one
class NewSessionFormComponent < ViewComponent::Base
  ID = "new-session"

  def initialize(hosts:)
    @hosts = hosts
  end
end
