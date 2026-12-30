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

  # The icon beside each tool's name, and a wrench beside any other's
  TOOL_ICONS = {
    "execute_ruby" => :command_line,
    "read_file" => :document_text,
    "edit_file" => :pencil,
    "search_history" => :magnifying_glass,
    "search_scripts" => :magnifying_glass,
    "list_attachments" => :paper_clip,
    "read_attachment" => :paper_clip,
    "upload_attachment" => :paper_clip,
    "share_attachment" => :share,
    "activate_skill" => :book_open,
    "wait" => :clock,
    "spawn_agent" => :plus,
    "message_agent" => :envelope,
    "list_agents" => :bars_3,
    "list_models" => :cube,
    "message_parent" => :envelope
  }.freeze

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
    when "search_history" then history_summary(arguments)
    when "search_scripts" then arguments["id"] ? "script #{arguments["id"]}" : arguments["query"]
    when "activate_skill" then arguments["name"]
    when "list_attachments" then [arguments["query"], arguments["type"]].compact_blank.join(", ").presence || "all"
    when "read_attachment" then ["attachment #{arguments["id"]}", ("to #{arguments["save_to"]}" if arguments["save_to"].present?)].compact.join(" ")
    when "upload_attachment" then arguments["path"]
    when "wait" then wait_summary(arguments)
    when "spawn_agent" then arguments["title"].presence || arguments["task"]
    when "message_agent" then [arguments["agent"], (arguments["stop"].to_s == "true") ? "stop" : arguments["message"]].compact_blank.join(": ")
    else arguments.values.first
    end
    text.to_s.truncate(120)
  end

  # search_history's: the entry it reads, the chat it pages through, or
  # the query, with any chats or projects it's narrowed to
  def history_summary(arguments)
    return arguments["id"] if arguments["id"].present?
    return "chat #{arguments["chat"]}#{" from #{arguments["offset"]}" if arguments["offset"].to_i > 1}" if arguments["chat"].present?
    scope = [*arguments["chats"], *arguments["projects"]].compact_blank
    [arguments["query"], ("in #{scope.join(", ")}" if scope.any?)].compact_blank.join(" ")
  end

  # wait's: how long, whether until a condition, and the model's note
  def wait_summary(arguments)
    return "cancel" if arguments["cancel"].to_s == "true"
    [("#{arguments["minutes"]} min" if arguments["minutes"]), ("or until its check" if arguments["until"].present?), arguments["note"]]
      .compact_blank.join(" · ")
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

  # The agent a spawn_agent call started, which the call links to, with
  # its state, as the agent broadcasts the call's message again as it
  # changes (Chat#broadcast_family_item)
  def agent
    return unless tool_call.name == "spawn_agent"
    return @agent if defined?(@agent)
    @agent = Chat.find_by(spawned_by_tool_call_id: tool_call.id)
  end

  def agent_path = host_project_chat_path(agent.project.host, agent.project, agent)

  # The agent's state, as [text, badge class]
  def agent_state
    return ["asking", "badge-info"] if agent.awaiting_parent?
    case agent.status
    when "generating" then ["working", "badge-info"]
    when "waiting" then ["needs approval", "badge-warning"]
    when "failed" then ["failed", "badge-error"]
    when "interrupted" then ["stopped", "badge-ghost"]
    else ["idle", "badge-ghost"]
    end
  end

  def call_icon = icon(TOOL_ICONS.fetch(tool_call.name, :wrench_screwdriver), class: "size-4 shrink-0 opacity-70")
end
