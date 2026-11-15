# One tmux session in a host's list: a link to its terminal, and a ⋮ menu to
# view it, open its directory in the editor, or kill it
class SessionRowComponent < ViewComponent::Base
  def initialize(host:, session:, windows:)
    @host, @session, @windows = host, session, windows
  end

  def details
    attached = " · #{@session.attached} attached" if @session.attached?
    "#{pluralize(@session.window_count, "window")}#{attached} · #{time_ago_in_words(@session.activity)} ago"
  end

  # Also the menu's anchor name, so it's a CSS ident, which host and session names may not be
  def menu_id = "session-menu-#{key}"

  def kill_form_id = "session-kill-#{key}"

  private

  def key = Digest::SHA256.hexdigest("#{@host.name}/#{@session.name}").first(16)
end
