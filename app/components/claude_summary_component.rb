# Which of a session's windows have Claude in them, and what it's doing
class ClaudeSummaryComponent < ViewComponent::Base
  STATES = {
    "busy" => ["●", "text-info"],
    "waiting" => ["?", "text-error"],
    "idle" => ["✓", "text-base-content/60"],
  }

  def initialize(windows:)
    @windows = Array(windows).select { |window| STATES.key?(window.claude) }
  end

  def render?
    @windows.any?
  end

  def call
    safe_join(@windows.map do |window|
      mark, color = STATES[window.claude]
      tag.span("#{mark} #{window.name}", class: "mr-2 #{color}")
    end)
  end
end
