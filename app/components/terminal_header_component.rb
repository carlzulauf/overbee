# The terminal page's top bar: back, connection status, the session's name
# and its windows, which the terminal controller fills in, and the menu
class TerminalHeaderComponent < ViewComponent::Base
  ICON_BUTTON = "btn btn-ghost btn-sm btn-square text-lg font-normal text-base-content/60"

  def initialize(host:, session:)
    @host, @session = host, session
  end
end
