# An auto-refresh toggle with a linked slider and number field, wired to the
# RefreshSettings Stimulus controller named by `controller`
class RefreshSettingsComponent < ViewComponent::Base
  DEFAULT_SECONDS = 20
  MIN_SECONDS = 5
  MAX_SECONDS = 300

  def initialize(controller:, name:)
    @controller, @name = controller, name
  end

  def target(name)
    { "#{@controller}-target": name }
  end

  def seconds_action
    "input->#{@controller}#mirror change->#{@controller}#changed"
  end

  def seconds_options
    { min: MIN_SECONDS, max: MAX_SECONDS, step: 1, id: nil, aria: { label: "Seconds between refreshes of #{@name}" } }
  end
end
