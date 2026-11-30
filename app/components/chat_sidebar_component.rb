# A project's chats: search over them, the active ones (most recently
# active first), and the archive, subscribed to their broadcasts. Search
# and the archive take the list's place, in its chat_list frame.
class ChatSidebarComponent < ApplicationComponent
  def initialize(project:, current: nil)
    @project, @current = project, current
  end
end
