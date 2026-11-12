# daisyUI's status dot, in one of the theme's colors
class StatusComponent < ViewComponent::Base
  COLORS = {
    success: "status-success",
    warning: "status-warning",
    error: "status-error",
    neutral: "status-neutral",
  }

  def initialize(color = :neutral, **attributes)
    @color = COLORS.fetch(color)
    @attributes = attributes
  end

  def call
    tag.span(**@attributes, class: ["status flex-none", @color, @attributes[:class]])
  end
end
