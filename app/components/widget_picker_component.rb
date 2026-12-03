# The cog menu on a project's page, of every kind of widget (Widgets.kinds).
# One a page has only one of is checked while it's there, and choosing it
# adds or removes it; one it can have many of is added again each time. One
# that can't be on the project is greyed out, saying why when hovered, and
# to a screen reader.
class WidgetPickerComponent < ApplicationComponent
  ID = "widget-picker"

  Item = Data.define(:kind, :reason, :placed) do
    def id = "#{ID}-#{kind.kind}"

    def single? = !kind.multiple
  end

  def initialize(project:)
    @project = project
  end

  def host = @project.host

  def items
    @items ||= begin
      placed = @project.widgets.to_a.group_by(&:kind)
      Widgets.kinds.values.map do |kind|
        Item.new(kind:, reason: kind.unavailable_reason(@project), placed: placed.fetch(kind.kind, []))
      end
    end
  end

  # Choosing it adds it, or for a single one that's there, removes it
  def form(item)
    if item.single? && item.placed.any?
      form_with url: host_project_widget_path(host, @project, item.placed.first), method: :delete, id: item.id, class: "hidden" do
      end
    else
      form_with url: host_project_widgets_path(host, @project), id: item.id, class: "hidden" do |form|
        form.hidden_field :kind, value: item.kind.kind, id: nil
      end
    end
  end
end
