# Which of a session's windows have Claude in them, and what it's doing
class ClaudeSummaryComponent < ViewComponent::Base
  STATES = {
    "busy" => ["●", "badge-info"],
    "waiting" => ["?", "badge-error"],
    "idle" => ["✓", "badge-ghost"],
  }

  def initialize(windows:)
    @windows = Array(windows).select { |window| STATES.key?(window.claude) }
  end

  def render?
    @windows.any?
  end

  def call
    tag.div(class: "mt-1 flex flex-wrap gap-1") do
      safe_join(@windows.map do |window|
        mark, color = STATES[window.claude]
        tag.span("#{mark} #{window.name}", class: "badge badge-sm badge-soft #{color}")
      end)
    end
  end
end
