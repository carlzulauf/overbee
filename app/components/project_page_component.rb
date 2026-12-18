# A project's page, rbbot's home: a header with the project's name, leading
# back to its landing page, and its tools (see ToolSwitcherComponent), and the
# chat below. The sidebar, with the project's chats, goes to the left of it, in
# a drawer that can be hidden.
class ProjectPageComponent < ApplicationComponent
  # The project's chats, beside the chat
  renders_one :sidebar
  # The chosen chat's history, or a new chat
  renders_one :chat
  # The chat's menu, at the end of the header
  renders_one :menu

  def initialize(project:)
    @project = project
    @host = project.host
  end
end
