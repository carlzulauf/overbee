# An auto-refresh toggle with a linked slider and number field, wired to the
# RefreshSettings Stimulus controller named by `controller`. In a form, as a
# widget's settings, toggle_name and seconds_name name its fields, and it
# starts from what's saved, within min and max.
class RefreshSettingsComponent < ApplicationComponent
  DEFAULT_SECONDS = 20
  MIN_SECONDS = 5
  MAX_SECONDS = 300

  def initialize(controller:, name:, enabled: false, seconds: DEFAULT_SECONDS, min: MIN_SECONDS, max: MAX_SECONDS,
    toggle_name: nil, seconds_name: nil)
    @controller, @name = controller, name
    @enabled, @seconds, @min, @max = enabled, seconds, min, max
    @toggle_name, @seconds_name = toggle_name, seconds_name
  end

  def target(name)
    {"#{@controller}-target": name}
  end

  def seconds_action
    "input->#{@controller}#mirror change->#{@controller}#changed"
  end

  def seconds_options
    {min: @min, max: @max, step: 1, id: nil, aria: {label: "Seconds between refreshes of #{@name}"}}
  end
end
