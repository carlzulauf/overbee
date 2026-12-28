# A widget on its project's page, as a card: its title, the actions its
# kind adds, a refresh button if it's lazy, and its menu: Settings… (see
# WidgetSettingsComponent), Move up, Move down and Remove. It spans the
# widget's width from lg up. Each kind's component renders its contents in
# one:
#
#   <%= render WidgetCardComponent.new(widget: @widget) do |card| %>
#     <% card.with_action { link_to "Open", … } %>
#     …
#   <% end %>
#
# A lazy kind's contents load after the page: the page renders the card by
# itself, lazy, with a frame to load them into from the widget's address,
# which renders the kind's component, card and all, for the frame in it.
# A kind that can't be on the project now says why in place of its contents.
# It's group/widget, for what's in it to show the frame in it's busy.
class WidgetCardComponent < ApplicationComponent
  # Whole class names, so Tailwind finds them
  SPANS = {1 => "lg:col-span-1", 2 => "lg:col-span-2", 3 => "lg:col-span-3"}

  renders_many :actions

  attr_reader :widget

  def self.settings_id(record) = dom_id(record, :settings)

  # data, for the section, as a kind's Stimulus controller
  def initialize(widget:, lazy: false, data: {})
    @widget, @lazy, @data = widget, lazy, data
  end

  def record = widget.record

  def project = widget.project

  def host = project.host

  # A column wide beside one two wide, it keeps to the left column from lg
  # up, so the narrow ones stack there and the wide ones take the rest.
  # Only the grid's placement changes, so a narrow screen keeps their order.
  def span
    pinned = widget.width == 1 && siblings.any? { it.widget.width == 2 }
    [SPANS.fetch(widget.width, SPANS[1]), ("lg:col-start-1" if pinned)].compact.join(" ")
  end

  def lazy_kind? = widget.class.lazy

  def unavailable = widget.unavailable_reason

  def frame_id = dom_id(record, :frame)

  def menu_id = dom_id(record, :menu)

  def settings_id = self.class.settings_id(record)

  def widget_path = host_project_widget_path(host, project, record)

  def move_path(direction) = move_host_project_widget_path(host, project, record, direction:)

  # The project's widgets, as they're loaded for the page, for whether this
  # one can move up or down
  def siblings = @siblings ||= project.widgets.to_a.sort_by { [it.position, it.id] }

  def first? = siblings.first == record

  def last? = siblings.last == record
end
