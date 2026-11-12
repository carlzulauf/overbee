# The flash, as a dismissable alert. Layouts place it: below the nav bar, or as a toast.
class FlashComponent < ViewComponent::Base
  def initialize(alert:, notice:)
    @alert, @notice = alert, notice
  end

  def render?
    @alert.present? || @notice.present?
  end

  def call
    tag.div(role: @alert ? "alert" : "status", class: ["alert", @alert ? "alert-error" : "alert-info"],
            data: { controller: "dismiss" }) do
      safe_join([
        tag.span(@alert || @notice, class: "flex-1"),
        tag.button("✕", type: "button", class: "btn btn-ghost btn-xs btn-circle", aria: { label: "Dismiss" },
                         data: { action: "dismiss#close" })
      ])
    end
  end
end
