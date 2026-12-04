# Add a widget, from the project menu: every kind of widget (Widgets.kinds),
# in a dialog in the middle of the window, searched by name as I type. The
# ones a page has once are switches, on while it's there, and choosing one
# adds or removes it; the ones it can have many of are added again each
# time, with how many it has. One that can't be on the project is greyed
# out, saying why when hovered, and to a screen reader.
class WidgetPickerComponent < ApplicationComponent
  ID = "widget-picker"

  Item = Data.define(:kind, :reason, :placed) do
    def id = "#{ID}-#{kind.kind}"

    def single? = !kind.multiple

    def on? = single? && placed.any?

    # What the search goes by
    def text = "#{kind.title} #{kind.description}".downcase
  end

  Group = Data.define(:title, :hint, :items)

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

  def groups
    single, multiple = items.partition(&:single?)
    [
      Group.new("Once per project", "On or off", single),
      Group.new("As many as you like", "Each adds another", multiple)
    ].select { it.items.any? }
  end

  def card_class(item)
    base = "flex h-full w-full items-start gap-3 rounded-box border p-3 text-left transition-colors"
    if item.reason
      "#{base} cursor-not-allowed border-base-300 opacity-50"
    elsif item.on?
      "#{base} border-primary bg-primary/10 hover:bg-primary/15"
    else
      "#{base} border-base-300 hover:border-primary/60 hover:bg-base-200"
    end
  end

  # Choosing it adds it, or for a single one that's on, removes it
  def form(item)
    if item.on?
      form_with url: host_project_widget_path(host, @project, item.placed.first), method: :delete, id: item.id, class: "hidden" do
      end
    else
      form_with url: host_project_widgets_path(host, @project), id: item.id, class: "hidden" do |form|
        form.hidden_field :kind, value: item.kind.kind, id: nil
      end
    end
  end
end
