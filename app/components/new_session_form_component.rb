# Starts a tmux session, on a host picked from a menu when there's more than one
class NewSessionFormComponent < ViewComponent::Base
  def initialize(hosts:)
    @hosts = hosts
  end
end
