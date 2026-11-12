# The terminal page's top bar: back, connection status, the session's name
# and its windows, which the terminal controller fills in, and the menu
class TerminalHeaderComponent < ViewComponent::Base
  def initialize(host:, session:)
    @host, @session = host, session
  end
end
