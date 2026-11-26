# One of a few choices, as a row of buttons, each submitting its value as
# `id` to a singular resource's update. With pill, the row is rounded and
# the others soft, as ToolSwitcherComponent's pill of icons is.
class PickerComponent < ViewComponent::Base
  # choices: [[label, value], ...]
  def initialize(url:, label:, choices:, current:, pill: false)
    @url, @label, @choices, @current, @pill = url, label, choices, current, pill
  end

  def call
    form_with url: @url, method: :patch, data: { turbo: false } do |form|
      tag.div(class: @pill ? ToolIcons::PILL : "join", role: "group", aria: { label: @label }) do
        safe_join(@choices.map do |label, value|
          chosen = value == @current
          form.button label, name: :id, value: value, aria: { pressed: chosen },
            class: ["btn btn-sm join-item", chosen_class(chosen)]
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
