# One tmux session in a host's list: a link to its terminal, and a kill button
class SessionRowComponent < ViewComponent::Base
  def initialize(host:, session:, windows:)
    @host, @session, @windows = host, session, windows
  end

  def details
    attached = " · #{@session.attached} attached" if @session.attached?
    "#{pluralize(@session.window_count, "window")}#{attached} · #{time_ago_in_words(@session.activity)} ago"
  end
end
