# One of a few choices, as a row of buttons, each submitting its value as
# `id` to a singular resource's update. With pill, the row is rounded and
# the others soft, as ToolSwitcherComponent's pill of icons is. With full_width,
# the row fills its container, its buttons sharing the width. With outline,
# the buttons are outlined. A color, such as "btn-primary", colors them all.
class PickerComponent < ApplicationComponent
  # A row of small buttons, joined into a pill by a join with the field
  # radius full, as ToolSwitcherComponent's and ToolPickerComponent's are too
  PILL = "join shrink-0 [--radius-field:9999px]"
  PILL_BUTTON = "btn btn-xs join-item px-2"

  # choices: [[label, value], ...]
  def initialize(url:, label:, choices:, current:, pill: false, full_width: false, outline: false, color: nil)
    @url, @label, @choices, @current = url, label, choices, current
    @pill, @full_width, @outline, @color = pill, full_width, outline, color
  end

  def call
    form_with url: @url, method: :patch, data: {turbo: false} do |form|
      tag.div(class: [@pill ? PILL : "join", ("w-full" if @full_width)], role: "group", aria: {label: @label}) do
        safe_join(@choices.map do |label, value|
          chosen = value == @current
          form.button label, name: :id, value: value, aria: {pressed: chosen},
            class: ["btn btn-sm join-item", ("flex-1" if @full_width), ("btn-outline" if @outline), @color, chosen_class(chosen)]
        end)
      end
    end
  end

  private

  def chosen_class(chosen)
    if chosen then "btn-active btn-primary"
    elsif @pill then "btn-soft"
    end
  end
end
