# A chat, its messages and their tool calls as JSON, for the rbbot CLI:
# what the API returns and ChatChannel broadcasts, from one place, so the
# two can't differ. Each record carries its broadcast_version, by which the
# CLI drops a broadcast older than what it has, as the page does.
module ChatPayload
  module_function

  # A chat as the lists show it
  def chat(chat)
    project = chat.project
    {
      slug: chat.slug,
      id: chat.id,
      title: chat.title_or_default,
      status: chat.status,
      error: chat.error,
      model: chat.llm_model&.slug,
      model_name: chat.llm_model_name,
      model_usable: chat.usable_model.present?,
      context_length: chat.llm_model&.effective_context_length,
      claude: chat.claude?,
      effort: chat.effort,
      auto_run: chat.auto_run?,
      auto_compact: chat.auto_compact?,
      auto_compact_at: chat.usable_model&.auto_compact_threshold,
      archived: chat.archived?,
      draft: chat.draft?,
      parent: chat.parent&.slug,
      wait: wait(chat.pending_wait),
      project: {key: project.key, directory: project.directory, machine: project.host.name},
      last_message_at: chat.last_message_at&.iso8601,
      created_at: chat.created_at.iso8601,
      version: chat.broadcast_version
    }
  end

  # A chat whole: every message, with its tool calls and their scripts
  def chat_with_messages(chat)
    messages = chat.messages.includes(tool_calls: :scripts).to_a
    chat(chat).merge(messages: messages.map { message(it) }, queued: queue(chat), last_reply: reply_stats(messages.rfind { it.assistant? && it.output_tokens && !it.compacted? }))
  end

  # A compaction's summary is the model's, not mine to read here, so its
  # content is left out, and what's shown is where it happened (and whether
  # it's still going), with my instructions for it
  def message(message)
    {
      id: message.id,
      role: message.role,
      content: message.compaction? ? "" : message.content,
      compacted: message.compacted?,
      compacting: message.compacting?,
      instructions: message.instructions,
      trigger: message.trigger,
      trigger_tokens: message.trigger_tokens,
      thinking: message.thinking,
      model_name: message.llm_model_name,
      interrupted: message.interrupted?,
      created_at: message.created_at.iso8601,
      stats: reply_stats(message),
      tool_calls: message.tool_calls.map { tool_call(it) },
      version: message.broadcast_version
    }
  end

  # The messages I've queued while the model replies, in order, read afresh
  def queue(chat)
    QueuedMessage.where(chat_id: chat.id).order(:id).map { queued_message(it) }
  end

  # The wait the model's set, that isn't over yet (see ChatWait), or nil
  def wait(wait)
    return unless wait
    {id: wait.id, note: wait.note, wake_at: wait.wake_at.iso8601, condition: wait.condition, check_every: wait.check_every,
     checks: wait.checks_count, last_checked_at: wait.last_checked_at&.iso8601, created_at: wait.created_at.iso8601}
  end

  def queued_message(queued)
    {id: queued.id, content: queued.content, created_at: queued.created_at.iso8601}
  end

  def tool_call(call)
    {
      id: call.id,
      name: call.name,
      arguments: call.arguments,
      status: call.status,
      question: call.question,
      decision: call.decision,
      reason: call.reason,
      result: call.result,
      script: (script(call.script) if call.name == "execute_ruby" && call.script),
      version: call.broadcast_version
    }
  end

  def script(script)
    lint = script.lint_result
    {
      id: script.id,
      status: script.status,
      source: script.source,
      source_run: script.source_run,
      lint_diff: lint&.diff.presence,
      lint_errors: lint&.errors.to_a.map(&:to_s),
      stdout: script.stdout,
      stderr: script.stderr,
      exit_status: script.exit_status,
      duration: script.duration,
      note: script.note
    }
  end

  # A reply's figures, as the chat shows them under its input
  def reply_stats(message)
    return unless message&.output_tokens
    message.slice(:input_tokens, :output_tokens, :cached_tokens, :context_tokens, :context_length, :tokens_per_second)
      .merge(text: message.stats, context_warning: message.context_warning?)
  end

  # What ChatChannel broadcasts
  def status_event(chat)
    {type: "status", chat: chat(chat), last_reply: reply_stats(chat.last_reply)}
  end

  def message_event(message)
    {type: "message", message: message(message)}
  end

  # The whole queue, whenever it changes. Its version is when it was read,
  # taken first, so a later read always wins.
  def queued_event(chat)
    version = (Time.current.to_r * 1_000_000).to_i
    {type: "queued", queued: queue(chat), version: version}
  end

  def output_event(call, output)
    {type: "output", tool_call_id: call.id, message_id: call.message_id, output: output.to_s.last(ChatReply::OUTPUT_TAIL), version: call.broadcast_version}
  end
end
