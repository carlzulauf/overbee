# The flash, as an alert colored by whether it's an alert or a notice
class FlashComponent < ViewComponent::Base
  def initialize(alert:, notice:, **attributes)
    @alert, @notice, @attributes = alert, notice, attributes
  end

  def render?
    @alert.present? || @notice.present?
  end

  def call
    tag.div(@alert || @notice, **@attributes, role: @alert ? "alert" : "status",
      class: ["alert alert-soft text-sm", @alert ? "alert-error" : "alert-info", @attributes[:class]])
  end
end
