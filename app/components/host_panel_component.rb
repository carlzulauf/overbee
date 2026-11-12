# A host on the dashboard: a dropdown of its controls, which loading the frame
# never touches, around the frame that loads its sessions
class HostPanelComponent < ViewComponent::Base
  include Turbo::FramesHelper

  def initialize(host:)
    @host = host
  end
end
