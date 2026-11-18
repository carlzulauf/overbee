# The model's reply to a chat, run by ChatReplyJob in a thread of its own:
# it streams the reply into Message records, broadcasting each as it grows,
# runs the tools the model calls through a Rbbot::Context, and goes on until
# the model answers, or a tool call waits on my approval.
#
# The conversation is rebuilt from the chat's records each time, as a plain
# RubyLLM::Chat, rather than kept by RubyLLM's acts_as_chat, which wants
# Active Storage, its own model registry and usage tables, and a provider
# configured globally. Each chat gets a RubyLLM.context of its own with its
# server's base URL and key, so chats on different servers don't share
# configuration across threads.
#
# Approval goes through RubyLLM's Tool#ask (see Rbbot::RubyLlmTool): when
# the chat isn't on auto-run, a call that needs approval pauses, is saved
# as waiting with its question, and the job ends. Once I've answered every
# waiting call, Chat#decide! starts another job, which rebuilds the
# conversation, runs the round again to the same questions, answers them
# from the records, and carries on.
#
# Replies in progress are kept by chat id, in process, since overbee runs
# one Puma, so Stop (ChatReply.stop) can cancel the stream and stop the
# script that's running.
#
# A chat on a Claude server is replied to by ClaudeReply instead, which
# keeps all this but how the model is asked.
class ChatReply
  # Tool rounds in one go, before the model is stopped
  ROUNDS = 25
  # Bad tool calls in a row, before the model is stopped
  BAD_CALLS = 3
  # How often a streaming message is saved and broadcast, in seconds
  BROADCAST_INTERVAL = 0.25
  # How often a running script's output is broadcast, and how much of it
  OUTPUT_INTERVAL = 0.5
  OUTPUT_TAIL = 64.kilobytes
  # How long a reply waits for the one before it to end, in seconds
  RETRY = 1
  # What I type to activate a skill directly: /name, and anything after it
  SKILL_COMMAND = /\A\/([a-z0-9]+(?:-[a-z0-9]+)*)(?=\s|\z)/

  INSTRUCTIONS = <<~TEXT
    You are rbbot, an assistant that works on a computer by writing Ruby. You work
    in a project: a directory on a host, described below.

    ## How you work

    - Do things with the execute_ruby tool: a Ruby script that runs on the host, in
      the project's directory. Use it to read and search files, run commands, and
      check and change the system. Don't guess what a script would tell you: run it.
    - Write plain, readable Ruby, top to bottom. Someone reads every script, often
      before it runs, so readability matters more than brevity. Once a script gets
      long, break it into methods.
    - Run commands from Ruby with `system` or `Open3` and an argv array, never a
      shell string or backticks. When a skill or instructions say to run a shell
      command, do it that way.
    - Use read_file to read a file and edit_file to change one, which shows me the
      change as a diff. search_scripts finds scripts run before, to reuse.
    - A script or an edit may need my approval first. If I reject it, I may say why:
      take that into account rather than trying the same thing again.
    - Keep replies short and to the point, in Markdown. Show code only when it helps.
  TEXT

  class TooManyBadCalls < StandardError; end

  @running = {}
  @lock = Mutex.new

  class << self
    # Stops the reply running for a chat id, if there is one, saying whether
    # it did. One that's ending already, as a Claude chat's does when a
    # message of mine came instead of an answer, says no, since the chat's
    # the next reply's by then (see ClaudeReply#stop).
    def stop(chat_id)
      reply = @lock.synchronize { @running[chat_id] }
      !!reply&.stop
    end

    def running?(chat_id)
      @lock.synchronize { @running.key?(chat_id) }
    end

    # Whether the chat's reply is running and waits in its thread for my
    # decisions, as a Claude chat's does, rather than ending to wait, to be
    # run again once I've answered, as RubyLLM's does
    def awaits_decisions?(chat_id)
      !!@lock.synchronize { @running[chat_id] }&.awaits_decisions?
    end

    # Runs the block as the chat's one reply, or not at all if it has one
    def register(reply)
      @lock.synchronize do
        return false if @running.key?(reply.chat.id)
        @running[reply.chat.id] = reply
      end
      yield
      true
    ensure
      @lock.synchronize { @running.delete(reply.chat.id) if @running[reply.chat.id].equal?(reply) }
    end

    # A RubyLLM chat with the model, configured for its server alone.
    # Ollama and other OpenAI-compatible servers are spoken to by Chat
    # Completions, and OpenRouter natively, with its provider routing in the
    # body for a model with providers pinned.
    def client(llm_model)
      endpoint = llm_model.endpoint
      provider = { "ollama" => :ollama, "openrouter" => :openrouter }.fetch(endpoint.kind, :openai)
      context = RubyLLM.context do |config|
        config.public_send(:"#{provider}_api_base=", endpoint.base_url)
        # OpenAI's client won't go without a key, which a local server doesn't need
        config.public_send(:"#{provider}_api_key=", endpoint.api_key || ("none" if provider == :openai))
      end
      context.chat(model: endpoint.model_id, provider: provider, assume_model_exists: true,
        protocol: (:chat_completions if provider == :openai))
        .with_provider_options(endpoint.provider_options)
    end
  end

  attr_reader :chat

  def initialize(chat)
    @chat = chat
    @output_lock = Mutex.new
  end

  # Unless the chat's stopped meanwhile. While another reply is still
  # running, as one that's just stopped to wait on me may be for a moment
  # after I answer, it's tried again shortly, and goes if the chat's still
  # generating then. The registry is ChatReply's, whichever kind of reply
  # this is, so a chat has one reply however its model's asked.
  def run
    return unless chat.status == "generating"
    started = ChatReply.register(self) { reply if chat.reload.status == "generating" }
    return if started
    Rails.logger.info "[rbbot] chat #{chat.id} already has a reply running; trying again in #{RETRY}s"
    ChatReplyJob.set(wait: RETRY).perform_later(chat.id)
  end

  # From another thread
  def stop
    @stopped = true
    @llm&.cancel
    @context&.stop
    true
  end

  def awaits_decisions? = false

  private

  def reply
    model = chat.usable_model or return fail!(unusable_model)
    build_context(model)
    return interrupt! if @stopped
    activate_typed_skill
    @llm = build_client(model)
    return interrupt! if @stopped
    finish(converse)
  rescue RubyLLM::CancelledError
    @failure ? fail!(@failure) : interrupt!
  rescue RubyLLM::ToolRoundLimitError
    fail!(too_many_rounds)
  rescue RubyLLM::Error => e
    Rails.logger.warn "[rbbot] chat #{chat.id}'s model failed: #{e.class}: #{e.message}"
    fail!(e.message.presence || e.class.name)
  rescue => e
    Rails.logger.error "[rbbot] chat #{chat.id}'s reply failed: #{e.class}: #{e.message}\n#{e.backtrace&.first(10)&.join("\n")}"
    fail!(e.message.presence || e.class.name)
  end

  # Runs the conversation until the model answers, or a call waits on me
  # with no decision yet. A call I've decided on asks again when its round
  # runs again, and is answered from its record.
  def converse
    @llm.complete { |chunk| stream(chunk) }
    while @llm.waiting?
      questions = @llm.pending_questions
      calls = questions.map { |question| record_for(question.tool_call) or raise "No record of the tool call #{question.tool_call.id}" }
      # What I approved is what runs: an edit whose diff came out otherwise
      # this time, as the file changed meanwhile, is asked about again
      questions.zip(calls).each do |question, call|
        call.update!(decision: nil, reason: nil) if call.decision && call.question != question.message
      end
      if calls.any? { |call| call.decision.nil? }
        questions.zip(calls).each { |question, call| call.update!(status: "waiting", question: question.message) }
        calls.map(&:message).uniq.each(&:broadcast_replace)
        return "waiting"
      end
      questions.zip(calls).each do |question, call|
        @llm.answer(question, { "decision" => call.decision, "reason" => call.reason }.compact)
      end
      @llm.complete { |chunk| stream(chunk) }
    end
    "idle"
  end

  def unusable_model
    "The chat's model, #{chat.llm_model_name || "none"}, can't be used. Pick another."
  end

  def too_many_rounds
    "The model ran #{ROUNDS} rounds of tools without answering, so it was stopped. Send a message to go on."
  end

  def build_context(model)
    @context = Rbbot::Context.new(host: chat.project.host, directory: chat.project.directory, chat: chat, model: model.model_id, approver: approver,
      on_output: ->(_stream, text) { output(text) })
    @context.activated_skills.merge(chat.activated_skills)
    if chat.environment
      @context.environment = chat.environment
    else
      chat.update!(environment: @context.environment)
    end
  end

  # How a call that needs approval is approved: by RubyLLM's Tool#ask,
  # unless the chat's on auto-run (see Rbbot::RubyLlmTool)
  def approver
    chat.auto_run? ? Rbbot::Approval::AUTO : ->(*) { raise "RubyLlmTool asks through the chat" }
  end

  def build_client(model)
    self.class.client(model)
      .with_instructions(instructions)
      .with_tools(*Rbbot::RubyLlmTool.for(@context))
      .with_tool_options(rounds: ROUNDS)
      .tap { |llm| rebuild(llm) }
      .after_message { |message| saved(message) }
      .before_tool_call { |call| running(call) }
  end

  def instructions
    [ INSTRUCTIONS, Rbbot::Probe.prompt(@context.environment), skills ].compact.join("\n")
  end

  def skills
    skills = @context.skills.skills
    return if skills.empty?
    "## Skills\n\nLoad one with activate_skill when a task matches it:\n\n" +
      skills.map { |skill| "- #{skill.name}: #{skill.description}" }.join("\n")
  end

  # The chat's messages, as RubyLLM takes them, keeping which record is
  # which of its tool calls, whose ids RubyLLM may give new ones. A call
  # without a result is left open only in the last message, where a round
  # is waiting to go on.
  def rebuild(llm)
    @records = {}
    messages = chat.messages.includes(:tool_calls).to_a
    messages.each do |message|
      next if message.assistant? && message.content.blank? && message.tool_calls.empty?
      calls = message.tool_calls.to_a
      if message != messages.last
        calls.select(&:open?).each { |call| call.update!(status: "stopped", result: "The tool call didn't finish.") }
      end
      first, *results = message.to_llm
      added = llm.add_message(first)
      added.tool_calls.values.zip(calls).each { |llm_call, call| @records[llm_call.id] = call }
      results.each do |result|
        call = calls.find { |candidate| candidate.call_id == result.tool_call_id }
        id = @records.key(call) || result.tool_call_id
        llm.add_message(role: :tool, content: result.content, tool_call_id: id)
      end
    end
  end

  def record_for(llm_call)
    @records[llm_call.id]
  end

  # A chunk of the reply being streamed, into a message created by the first
  def stream(chunk)
    now = Time.current
    start_draft(@llm.model.id, first_token_at: now) unless @draft
    add_to_draft(content: (chunk.content if chunk.content.is_a?(String)), thinking: chunk.thinking&.text, at: now)
  end

  # The message the model's streaming, shown at once, and as it grows
  def start_draft(llm_model_name, first_token_at: nil)
    @draft = chat.messages.create!(role: "assistant", llm_model_name: llm_model_name, first_token_at: first_token_at)
    @chunks = 0
    @content = +""
    @thinking = +""
    @broadcast_at = first_token_at || Time.current
    @draft.broadcast_append
  end

  # A chunk streamed, saved and broadcast at most every BROADCAST_INTERVAL
  def add_to_draft(content: nil, thinking: nil, at: Time.current)
    @chunks += 1
    @content << content if content
    @thinking << thinking if thinking
    @draft.first_token_at ||= at
    @draft.last_token_at = at
    return if at - @broadcast_at < BROADCAST_INTERVAL
    @broadcast_at = at
    @draft.update!(content: @content, thinking: @thinking.presence)
    @draft.broadcast_replace
  end

  # Each message RubyLLM adds: the model's, or a tool's result
  def saved(llm_message)
    case llm_message.role
    when :assistant then finish_message(llm_message)
    when :tool then tool_result(llm_message)
    end
  end

  def finish_message(llm_message)
    streamed = !!@draft
    message = @draft || chat.messages.build(role: "assistant", llm_model_name: @llm.model.id)
    chunks = streamed ? @chunks : 0
    @draft = nil
    message.assign_attributes(content: llm_message.content.to_s, interrupted: llm_message.cancelled?)
    message.thinking = llm_message.thinking.text if llm_message.thinking&.text.present?
    message.assign_attributes(token_stats(llm_message.tokens, chunks, message))
    message.save!
    llm_message.tool_calls.each_value do |llm_call|
      @records[llm_call.id] = message.tool_calls.create!(call_id: llm_call.id, name: llm_call.name, arguments: llm_call.arguments || {})
    end
    chat.update!(last_message_at: Time.current)
    streamed ? message.broadcast_replace : message.broadcast_append
  end

  # Output tokens from the provider, or else the chunks streamed; the rate
  # from the first token to the last; the context as the prompt and reply
  def token_stats(tokens, chunks, message)
    output = tokens.output || chunks.nonzero?
    prompt = [ tokens.input, tokens.cache_read, tokens.cache_write ].compact.sum if tokens.input
    streamed = message.last_token_at && message.first_token_at && (message.last_token_at - message.first_token_at)
    {
      input_tokens: prompt, output_tokens: output, cached_tokens: tokens.cache_read,
      context_tokens: (prompt + output.to_i if prompt),
      context_length: chat.llm_model&.effective_context_length,
      tokens_per_second: (output / streamed if output && streamed && streamed > 0 && chunks > 1)
    }
  end

  # A message of mine that starts with /name activates that skill before
  # the model replies, as if the model had called activate_skill, so the
  # chat shows it as a tool call and the model reads it as one. Returns the
  # message with the call, if it did.
  def activate_typed_skill
    last = chat.messages.last
    return unless last&.user?
    name = last.content[SKILL_COMMAND, 1]
    return unless name && @context.skills[name]
    result = Rbbot::Tools.call("activate_skill", { "name" => name }, @context)
    message = chat.messages.create!(role: "assistant", content: "", llm_model_name: chat.llm_model_name)
    message.tool_calls.create!(call_id: "call_#{SecureRandom.alphanumeric(12)}", name: "activate_skill",
      arguments: { "name" => name }, status: "done", result: result)
    chat.update!(activated_skills: @context.activated_skills.to_a)
    message.broadcast_append
    message
  end

  def running(llm_call)
    call = record_for(llm_call) or return
    start_call(call)
  end

  # A call starting to run, shown with its script's output as it comes
  def start_call(call)
    @context.tool_call_id = call.id
    call.update!(status: "running")
    @output_lock.synchronize { @live = ({ call: call, text: +"", at: Time.current } if call.name == "execute_ruby") }
    call.message.broadcast_replace
  end

  # A running script's output, from the runner's threads, broadcast with
  # its tool call a couple of times a second, the last of it at most
  def output(text)
    @output_lock.synchronize do
      live = @live or return
      live[:text] << text
      live[:text] = live[:text].last(OUTPUT_TAIL) if live[:text].bytesize > OUTPUT_TAIL * 2
      now = Time.current
      return if now - live[:at] < OUTPUT_INTERVAL
      live[:at] = now
      # On the runner's reader thread, which gives back the connection
      # rendering takes once it's done
      ActiveRecord::Base.connection_pool.with_connection do
        live[:call].broadcast_live_output(live[:text].last(OUTPUT_TAIL))
      end
    end
  end

  def tool_result(llm_message)
    end_call
    call = @records[llm_message.tool_call_id] or return
    record_result(call, llm_message.content.to_s)
    count_bad_call(call.result)
  end

  # Nothing's running now
  def end_call
    @context.tool_call_id = nil
    @output_lock.synchronize { @live = nil }
  end

  # What came of a call, which the model reads. Its chat is the call's own
  # record, which is this reply's chat unless the call was found apart from
  # it, on another thread.
  def record_result(call, result, status: "done")
    call.update!(status: status, result: result)
    call.scripts.reset
    call.message.chat.update!(activated_skills: @context.activated_skills.to_a)
    call.message.broadcast_replace
  end

  # A call of a tool that isn't there, or with arguments that don't fit,
  # comes back to the model as an error, which it can try again after. A
  # model that keeps doing it is stopped.
  def count_bad_call(result)
    bad = result.start_with?("Error:") || result.match?(/\A\{"error":/)
    @bad_calls = bad ? @bad_calls.to_i + 1 : 0
    halt("The model made #{BAD_CALLS} bad tool calls in a row, so it was stopped.") if @bad_calls >= BAD_CALLS
  end

  # Stops the model, so the reply fails with failure
  def halt(failure)
    @failure = failure
    @llm.cancel
  end

  def finish(status)
    chat.update!(status: status, error: nil)
    chat.broadcast_status
  end

  def interrupt!
    finish_draft
    chat.interrupt!("Stopped.")
    chat.broadcast_status
  end

  def fail!(error)
    finish_draft
    chat.close_open_tool_calls("The reply failed before it ran.", statuses: %w(pending running))
    chat.update!(status: "failed", error: error)
    chat.broadcast_status
  end

  # A message cut short, whose stream RubyLLM didn't keep
  def finish_draft
    return unless @draft
    @draft.update!(content: @content, thinking: @thinking.presence, interrupted: true)
    @draft.broadcast_replace
    @draft = nil
  end
end
