# The terminal page's top bar: back, the project's tools, connection status, the session's name
# and its windows, which the terminal controller fills in, and the menu
class TerminalHeaderComponent < ApplicationComponent
  def initialize(host:, session:, project: nil)
    @host, @session, @project = host, session, project
  end
end
