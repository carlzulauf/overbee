module Rbbot
  # One thing in a chat's history, as search_history shows it to the model:
  # a message, its thinking, a script run with execute_ruby, or another
  # tool's call. Each is named by its kind and id, its ref (script:812),
  # which search_history reads it whole by.
  HistoryEntry = Data.define(:kind, :record) do
    def self.parse_ref(ref)
      kind, id = ref.to_s.strip.split(":", 2)
      [kind, Integer(id, exception: false)] if HistorySearch::KINDS.include?(kind)
    end

    # The entry a ref names, or nil
    def self.find(ref)
      kind, id = parse_ref(ref)
      return unless id
      record = HistorySearch::MODELS.fetch(kind).constantize.find_by(id:)
      record = nil if record.is_a?(Script) && !record.by_model?
      record = nil if record.is_a?(Message) && ((kind == "thinking") ? record.thinking : record.content).blank?
      new(kind:, record:) if record
    end

    # A chat's history in order: each message's thinking, then what it said,
    # then its tool calls, an execute_ruby call as the script it ran.
    # Compactions' summaries are left out, as they aren't what was said.
    def self.for_chat(chat)
      messages = chat.messages.where.not(role: "compaction").includes(tool_calls: :scripts)
      messages.flat_map do |message|
        entries = []
        entries << new(kind: "thinking", record: message) if message.thinking.present?
        entries << new(kind: "message", record: message) if message.content.present?
        message.tool_calls.each do |call|
          script = call.script if call.name == "execute_ruby"
          entries << (script ? new(kind: "script", record: script) : new(kind: "tool", record: call))
        end
        entries
      end
    end

    def ref = "#{kind}:#{record.id}"

    def created_at = record.created_at

    def chat
      case record
      when ToolCall then record.message.chat
      else record.chat
      end
    end

    # One line: its ref, what it is, its chat, unless chat is false, and its
    # time at zone, an offset (-06:00). A chat in another project than
    # project says which.
    def heading(project = nil, chat: true, zone: "+00:00")
      parts = ["[#{ref}] #{label}"]
      parts << place(project) if chat
      parts << created_at.getlocal(zone).strftime("%Y-%m-%d %H:%M %:z")
      parts.join(", ")
    end

    def place(project)
      return "not in a chat" unless chat
      other = ", project #{chat.project.name}" if chat.project_id != project&.id
      "chat #{chat.id} (#{chat.slug || chat.title_or_default})#{other}"
    end

    # What it is: whose message, a script's host, directory and status, a
    # tool's name
    def label
      case kind
      when "message" then "#{record.role} message"
      when "thinking" then "the model's thinking"
      when "script" then "script on #{record.host_name} in #{record.directory}, #{script_status}"
      else "#{record.name} call"
      end
    end

    # It whole, each part cut to limit characters
    def text(limit)
      case kind
      when "message" then Rbbot.truncate(record.content.strip, limit)
      when "thinking" then Rbbot.truncate(record.thinking.strip, limit)
      when "script" then script_text(limit)
      else tool_text(limit)
      end
    end

    private

    def script_status
      (record.status == "ran") ? "exit #{record.exit_status}" : record.status.humanize(capitalize: false)
    end

    def script_text(limit)
      text = "```ruby\n#{Rbbot.truncate(record.source_run.presence || record.source, limit).chomp}\n```"
      output = record.output
      output.present? ? "#{text}\nOutput:\n```\n#{Rbbot.truncate(output, limit).chomp}\n```" : text
    end

    def tool_text(limit)
      arguments = JSON.pretty_generate(record.arguments.presence || {})
      text = "Arguments:\n```json\n#{Rbbot.truncate(arguments, limit)}\n```"
      record.result.present? ? "#{text}\nResult:\n```\n#{Rbbot.truncate(record.result, limit).chomp}\n```" : text
    end
  end
end
