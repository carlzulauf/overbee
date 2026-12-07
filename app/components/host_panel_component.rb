# A host on the dashboard: a popover menu of its controls, which loading the
# frame never touches, around the frame that loads its sessions. The first
# can't move up, nor the last down.
class HostPanelComponent < ApplicationComponent
  def initialize(host:, first: false, last: false)
    @host = host
    @first = first
    @last = last
  end

  # Also the menu's anchor name, so it's a CSS ident, which a host's name may not be
  def menu_id = dom_id(@host, :controls)
end
