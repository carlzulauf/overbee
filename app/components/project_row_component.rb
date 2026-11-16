# One project in a host's list: a link to its page, and a ⋮ menu to view it,
# open its terminal or its directory in the editor, or kill its session. An
# active one shows its session's windows and agents, and an inactive one when
# it was last accessed. Either is marked while one of its rbbot chats is
# generating, or waiting on my approval.
class ProjectRowComponent < ViewComponent::Base
  CHAT_STATES = {
    "generating" => ["● rbbot", "badge-info", "rbbot is working"],
    "waiting" => ["? rbbot", "badge-error", "rbbot is waiting for your approval"],
  }

  def initialize(host:, project:, windows: nil, chat_state: nil)
    @host, @project, @windows, @chat_state = host, project, windows, chat_state
  end

  def chat_marker
    return unless CHAT_STATES.key?(@chat_state)
    mark, color, title = CHAT_STATES[@chat_state]
    tag.span(mark, class: "badge badge-sm badge-soft #{color}", title: title)
  end

  def details
    return accessed unless @project.active?
    session = @project.session
    attached = " · #{session.attached} attached" if session.attached?
    "#{pluralize(session.window_count, "window")}#{attached} · #{time_ago_in_words(session.activity)} ago"
  end

  def accessed
    if @project.accessed_at
      "Accessed #{time_ago_in_words(@project.accessed_at)} ago"
    else
      "Not yet accessed"
    end
  end

  # Also the menu's anchor name, so it's a CSS ident, which host and project names may not be
  def menu_id = "project-menu-#{key}"

  def kill_form_id = "project-kill-#{key}"

  private

  def key = Digest::SHA256.hexdigest("#{@host.name}/#{@project.key}").first(16)
end
