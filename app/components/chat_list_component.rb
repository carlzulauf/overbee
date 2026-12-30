# The chats sidebar's list, in its chat_list frame: the active chats, with
# the project's Ruby processes above them and the way to the archive below;
# the archived chats; or what a search found.
class ChatListComponent < ApplicationComponent
  VIEWS = %i[active archived search].freeze

  def initialize(project:, view: :active, current: nil, results: [], query: nil)
    raise ArgumentError, "unknown view #{view.inspect}" unless VIEWS.include?(view)
    @project, @view, @current, @results, @query = project, view, current, results, query
  end

  def chats = @project.persisted? ? @project.chats : Chat.none

  def archived_count = @archived_count ||= chats.archived.count

  def result_path(result) = host_project_chat_path(@project.host, @project, result.chat, at: result.anchor, anchor: result.anchor)

  def empty_item(text) = tag.li(text, class: "hidden px-2 py-1 text-sm opacity-60 only:block")
end
