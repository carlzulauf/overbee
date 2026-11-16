# A project's page, rbbot's home: a header with the project's name and its
# Terminal and Editor buttons, and the chat below. The sidebar, with the
# project's chats, goes to the left of it, in a drawer that can be hidden.
class ProjectPageComponent < ViewComponent::Base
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

  # A button's icon, shown only on a phone, where its label isn't
  def icon(path)
    tag.svg(tag.path(d: path), class: "size-4 sm:hidden", viewBox: "0 0 24 24", fill: "none", stroke: "currentColor",
      "stroke-width": "1.75", "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": "true")
  end
end
