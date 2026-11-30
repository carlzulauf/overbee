# A vertical list of a kind's skills, extensions or tools, on the Settings
# page, each with a toggle that turns it on or off at once
# (ContextTogglesController), or what to say when there are none
class ContextItemsComponent < ApplicationComponent
  def initialize(kind:, items:, empty: "None.")
    raise ArgumentError, "unknown kind #{kind.inspect}" unless ContextToggle::KINDS.include?(kind)
    @kind, @items, @empty = kind, items, empty
  end

  def item_id(item) = "context-#{@kind}-#{item.name.parameterize}"
end
