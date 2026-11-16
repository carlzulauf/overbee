# One project in a host's list: a link to its page, and a ⋮ menu to view it,
# open its terminal or its directory in the editor, or kill its session. An
# active one shows its session's windows and agents, and an inactive one when
# it was last accessed.
class ProjectRowComponent < ViewComponent::Base
  def initialize(host:, project:, windows: nil)
    @host, @project, @windows = host, project, windows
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
