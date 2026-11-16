# A project's page, rbbot's home: a header with the project's name and its
# Terminal and Editor buttons, and the chat below. The sidebar, with the
# project's chats, goes to the left of it.
class ProjectPageComponent < ViewComponent::Base
  # The project's chats, beside the chat
  renders_one :sidebar
  # The chosen chat's history, or a new chat
  renders_one :chat

  def initialize(project:)
    @project = project
    @host = project.host
  end
end
