# The flash, as a toast at the top of the page
class FlashComponent < ViewComponent::Base
  def initialize(alert:, notice:)
    @alert, @notice = alert, notice
  end

  def render?
    @alert.present? || @notice.present?
  end

  def call
    tag.div(class: "toast toast-top toast-center z-50") do
      tag.div(role: @alert ? "alert" : "status", class: ["alert", @alert ? "alert-error" : "alert-info"]) do
        tag.span(@alert || @notice)
      end
    end
  end
end
