# Picks the terminal emulator this device uses, submitting on change
class EmulatorSwitcherComponent < ViewComponent::Base
  def initialize(current:)
    @current = current
  end

  def call
    form_with url: emulator_path, method: :patch, data: { controller: "autosubmit", turbo: false }, class: "inline" do |form|
      form.select :id, options_for_select(Emulator.all.map { |emulator| [emulator.label, emulator.id] }, @current.id),
        {}, aria: { label: "Terminal emulator" }, data: { action: "change->autosubmit#submit" },
        class: "select select-sm w-auto"
    end
  end
end
