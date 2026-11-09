module ApplicationHelper
  CLAUDE_STATES = { "busy" => ["●", "text-sky-400"], "waiting" => ["?", "text-red-400"], "idle" => ["✓", "text-zinc-400"] }

  # Which windows have Claude in them, and what it's doing
  def claude_summary(windows)
    safe_join(Array(windows).filter_map do |window|
      mark, color = CLAUDE_STATES[window.claude]
      tag.span("#{mark} #{window.name}", class: "mr-2 #{color}") if mark
    end)
  end
end
