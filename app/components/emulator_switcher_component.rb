# Picks the terminal emulator this device uses, one button per emulator
class EmulatorSwitcherComponent < ViewComponent::Base
  def initialize(current:)
    @current = current
  end

  def call
    form_with url: emulator_path, method: :patch, data: { turbo: false } do |form|
      tag.div(class: "join", role: "group", aria: { label: "Terminal emulator" }) do
        safe_join(Emulator.all.map do |emulator|
          form.button emulator.label, name: :id, value: emulator.id, aria: { pressed: emulator.id == @current.id },
            class: ["btn btn-sm join-item", ("btn-active btn-primary" if emulator.id == @current.id)]
        end)
      end
    end
  end
end
