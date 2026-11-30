# A tool the model called, where it called it in its turn: a collapsed block
# with the tool's name and a line about the call (for execute_ruby, the
# script's first line, its exit status and how long it took). Opened, it
# shows what the tool did: the highlighted script, the linter's warnings (or,
# for scripts from before they were warnings, its corrections as a diff) and
# the output, or edit_file's diff, or what the tool returned.
#
# A call waiting on my approval is open, with Run and Reject, and is the one
# kind shown when tool calls are hidden (see application.css).
class ToolCallComponent < ApplicationComponent
  # More output than this is cut to its start and end in the page
  OUTPUT_LIMIT = 200.kilobytes

  def initialize(tool_call:, live_output: nil)
    @tool_call = tool_call
    @live_output = live_output
    @script = tool_call.script if tool_call.name == "execute_ruby"
  end

  attr_reader :tool_call, :script, :live_output

  def chat = @chat ||= tool_call.message.chat
  def ruby? = tool_call.name == "execute_ruby"

  def open?
    tool_call.waiting? && tool_call.decision.nil?
  end

  # The line beside the tool's name
  def summary
    arguments = tool_call.arguments
    text = case tool_call.name
    when "execute_ruby" then arguments["code"].to_s.lines.map(&:strip).find(&:present?)
    when "read_file", "edit_file" then arguments["path"]
    when "search_scripts" then arguments["id"] ? "script #{arguments["id"]}" : arguments["query"]
    when "activate_skill" then arguments["name"]
    when "list_attachments" then [arguments["query"], arguments["type"]].compact_blank.join(", ").presence || "all"
    when "read_attachment" then ["attachment #{arguments["id"]}", ("to #{arguments["save_to"]}" if arguments["save_to"].present?)].compact.join(" ")
    when "upload_attachment" then arguments["path"]
    else arguments.values.first
    end
    text.to_s.truncate(120)
  end

  # How it went, as [text, badge class], or nil
  def outcome
    return @outcome if defined?(@outcome)
    @outcome = case tool_call.status
    when "pending" then ["queued", "badge-ghost"]
    when "running" then ["running", "badge-info"]
    when "waiting"
      if tool_call.decision.nil? then ["needs approval", "badge-warning"]
      elsif tool_call.decision == "run" then ["approved", "badge-ghost"]
      else ["rejected", "badge-ghost"]
      end
    when "stopped" then ["stopped", "badge-ghost"]
    else ruby? ? script_outcome : (["error", "badge-error"] if tool_call.result.to_s.start_with?("Error:"))
    end
  end

  # Soft, but for an approval, which stands out
  def outcome_class
    open? ? outcome.last : "badge-soft #{outcome.last}"
  end

  def script_outcome
    return unless script
    case script.status
    when "ran" then ["exit #{script.exit_status}", (script.exit_status == 0) ? "badge-success" : "badge-error"]
    when "timed_out" then ["timed out", "badge-error"]
    when "stopped" then ["stopped", "badge-ghost"]
    when "failed" then ["failed", "badge-error"]
    when "rejected" then ["syntax error", "badge-error"]
    when "declined" then ["declined", "badge-ghost"]
    end
  end

  def duration
    return unless script&.duration
    seconds = script.duration
    (seconds < 10) ? "#{seconds.round(2)}s" : "#{seconds.round}s"
  end

  def lint = script&.lint_result

  # What a script defined in its chat's Ruby process, as the model's told
  def definitions
    names = script&.definitions.to_h.filter_map do |kind, list|
      "#{Rbbot::Tools::ExecuteRuby::KINDS.fetch(kind, kind)} #{list.join(", ")}" if list.present?
    end
    "Defined #{names.join("; ")}" if names.present?
  end

  # The script as it ran (after the linter's corrections, for an old one), or as it was sent
  def source
    script ? script.source_run.presence || script.source : tool_call.arguments["code"].to_s
  end

  def output_text(text)
    Rbbot.truncate(text.to_s, OUTPUT_LIMIT)
  end

  # edit_file's diff: what it returns once written, or what I'm asked
  def edit_diff
    tool_call.result.to_s if tool_call.result.to_s.start_with?("---", "@@")
  end

  def question_html
    Markdown.to_html(tool_call.question, attachments: Attachments.new(chat.project))
  end

  def highlight(source, language)
    Markdown.highlight(source, language)
  end

  def icon
    paths = case tool_call.name
    when "execute_ruby" then "m6.75 7.5 3 2.25-3 2.25m4.5 0h3m-9 8.25h13.5A2.25 2.25 0 0 0 21 18V6a2.25 2.25 0 0 0-2.25-2.25H5.25A2.25 2.25 0 0 0 3 6v12a2.25 2.25 0 0 0 2.25 2.25Z"
    when "read_file" then "M19.5 14.25v-2.625a3.375 3.375 0 0 0-3.375-3.375h-1.5A1.125 1.125 0 0 1 13.5 7.125v-1.5a3.375 3.375 0 0 0-3.375-3.375H8.25m0 12.75h7.5m-7.5 3H12M10.5 2.25H5.625c-.621 0-1.125.504-1.125 1.125v17.25c0 .621.504 1.125 1.125 1.125h12.75c.621 0 1.125-.504 1.125-1.125V11.25a9 9 0 0 0-9-9Z"
    when "edit_file" then "m16.862 4.487 1.687-1.688a1.875 1.875 0 1 1 2.652 2.652L10.582 16.07a4.5 4.5 0 0 1-1.897 1.13L6 18l.8-2.685a4.5 4.5 0 0 1 1.13-1.897l8.932-8.931Zm0 0L19.5 7.125"
    when "search_scripts" then "m21 21-5.197-5.197m0 0A7.5 7.5 0 1 0 5.196 5.196a7.5 7.5 0 0 0 10.607 10.607Z"
    when "list_attachments", "read_attachment", "upload_attachment" then "m18.375 12.739-7.693 7.693a4.5 4.5 0 0 1-6.364-6.364l10.94-10.94A3 3 0 1 1 19.5 7.372L8.552 18.32m.009-.01-.01.01m5.699-9.941-7.81 7.81a1.5 1.5 0 0 0 2.112 2.13"
    when "activate_skill" then "M12 6.042A8.967 8.967 0 0 0 6 3.75c-1.052 0-2.062.18-3 .512v14.25A8.987 8.987 0 0 1 6 18c2.305 0 4.408.867 6 2.292m0-14.25a8.966 8.966 0 0 1 6-2.292c1.052 0 2.062.18 3 .512v14.25A8.987 8.987 0 0 0 18 18a8.967 8.967 0 0 0-6 2.292m0-14.25v14.25"
    else "M11.42 15.17 17.25 21A2.652 2.652 0 0 0 21 17.25l-5.877-5.877M11.42 15.17l2.496-3.03c.317-.384.74-.626 1.208-.766M11.42 15.17l-4.655 5.653a2.548 2.548 0 1 1-3.586-3.586l6.837-5.63m5.108-.233c.55-.164 1.163-.188 1.743-.14a4.5 4.5 0 0 0 4.486-6.336l-3.276 3.277a3.004 3.004 0 0 1-2.25-2.25l3.276-3.276a4.5 4.5 0 0 0-6.336 4.486c.091 1.076-.071 2.264-.904 2.95l-.102.085"
    end
    tag.svg(tag.path(d: paths), class: "size-4 shrink-0 opacity-70", viewBox: "0 0 24 24", fill: "none", stroke: "currentColor",
      "stroke-width": "1.75", "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": "true")
  end
end
