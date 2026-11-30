# One of a project's tools to choose, as ToolSwitcherComponent's pill of
# icons, each named on hover, the chosen one active. Each submits its tool
# as `id` to a singular resource's update, as PickerComponent's buttons do.
class ToolPickerComponent < ApplicationComponent
  include ToolIcons

  # choices: [[name, tool], ...]
  def initialize(url:, label:, choices:, current:)
    @url, @label, @choices, @current = url, label, choices, current
  end

  def call
    form_with url: @url, method: :patch, data: {turbo: false} do |form|
      tag.div(class: PickerComponent::PILL, role: "group", aria: {label: @label}) do
        safe_join(@choices.map do |name, tool|
          chosen = tool == @current
          form.button tool_icon(tool), name: :id, value: tool, title: name, aria: {label: name, pressed: chosen},
            class: [PickerComponent::PILL_BUTTON, chosen ? "btn-primary" : "btn-soft"]
        end)
      end
    end
  end
end
