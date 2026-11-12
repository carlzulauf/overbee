# One of a few choices, as a row of buttons, each submitting its value as
# `id` to a singular resource's update
class PickerComponent < ViewComponent::Base
  # choices: [[label, value], ...]
  def initialize(url:, label:, choices:, current:)
    @url, @label, @choices, @current = url, label, choices, current
  end

  def call
    form_with url: @url, method: :patch, data: { turbo: false } do |form|
      tag.div(class: "join", role: "group", aria: { label: @label }) do
        safe_join(@choices.map do |label, value|
          chosen = value == @current
          form.button label, name: :id, value: value, aria: { pressed: chosen },
            class: ["btn btn-sm join-item", ("btn-active btn-primary" if chosen)]
        end)
      end
    end
  end
end
