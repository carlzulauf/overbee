# Notes in Markdown, rendered as the chat's messages are, with an Edit
# button for its settings, where they're written
class Widgets::NotesComponent < Widgets::BaseComponent
  def settings_id = WidgetCardComponent.settings_id(widget.record)

  def html = Markdown.to_html(widget.body, id: dom_id(widget.record), attachments: Attachments.new(project))
end
