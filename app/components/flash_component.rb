# The flash, as a toast that closes by itself after a few seconds, or when
# dismissed. Layouts stack them in #toasts, and turbo streams append to it.
# It's temporary, so a page Turbo caches doesn't show it again.
class FlashComponent < ApplicationComponent
  def initialize(alert:, notice:)
    @alert, @notice = alert, notice
  end

  def render?
    @alert.present? || @notice.present?
  end

  def call
    tag.div(role: @alert ? "alert" : "status",
      class: ["alert pointer-events-auto w-full max-w-lg shadow-lg", @alert ? "alert-error" : "alert-info"],
      data: {controller: "toast", turbo_temporary: true}) do
      safe_join([
        tag.span(@alert || @notice, class: "flex-1"),
        tag.button(icon(:x_mark), type: "button", class: "btn btn-ghost btn-xs btn-circle", aria: {label: "Dismiss"},
          data: {action: "toast#close"})
      ])
    end
  end
end
