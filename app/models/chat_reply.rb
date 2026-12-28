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
#
# A compaction (see Chat#compact!) is run as a reply too: the model's given
# the conversation, without tools, and asked for a summary of it, which
# streams into the compaction rather than a message of its own, and once
# it's written, the chat's compacted.
class ChatReply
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
      provider = {"ollama" => :ollama, "openrouter" => :openrouter}.fetch(endpoint.kind, :openai)
      context = RubyLLM.context do |config|
        config.public_send(:"#{provider}_api_base=", endpoint.base_url)
        # OpenAI's client won't go without a key, which a local server doesn't need
        config.public_send(:"#{provider}_api_key=", endpoint.api_key || ("none" if provider == :openai))
      end
      context.chat(model: endpoint.model_id, provider: provider, assume_model_exists: true,
        protocol: (:chat_completions if provider == :openai))
        .with_provider_options(endpoint.provider_options)
        # overbee compacts a chat itself, from its records (see
        # Chat#compaction_due?), so neither the provider's compaction nor
        # RubyLLM's trimming of old tool results changes what the model's
        # given, whatever a RubyLLM update makes the default
        .with_compaction(false)
        .with_context_budget(nil)
    end
  end

  attr_reader :chat

  def initialize(chat)
    @chat = chat
    @output_lock = Mutex.new
    @live = {}
    @steer_lock = Mutex.new
    @steering = Set.new
    @round_lock = Mutex.new
    @round_chars = 0
  end

  # Unless the chat's stopped meanwhile. While another reply is still
  # running, as one that's just stopped to wait on me may be for a moment
  # after I answer, it's tried again shortly, and goes if the chat's still
  # generating then. The registry is ChatReply's, whichever kind of reply
  # this is, so a chat has one reply however its model's asked.
  def run
    return unless chat.status == "generating"
    started = ChatReply.register(self) do
      reply if chat.reload.status == "generating"
    ensure
      @context&.close_connectors
    end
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
    @compaction = chat.pending_compaction
    @model = chat.reply_model or return fail!(unusable_model)
    build_context(@model)
    return interrupt! if @stopped
    activate_typed_skill unless @compaction
    @first_request = chat.context_estimate unless @compaction
    @llm = build_client(@model)
    return interrupt! if @stopped
    finish(@compaction ? compact : converse)
  rescue RubyLLM::CancelledError
    @failure ? fail!(@failure) : interrupt!
  rescue RubyLLM::Error => e
    return overflowed!(e) if !@compaction && overflow?(e)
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
        @llm.answer(question, {"decision" => call.decision, "reason" => call.reason}.compact)
      end
      @llm.complete { |chunk| stream(chunk) }
    end
    "idle"
  end

  # The compaction's summary, asked for after the conversation, and
  # streamed into it, however the conversation fits the model (see
  # Compaction.way): whole, or else from the records, or else in pieces,
  # each falling back to the next if the model's context overflows
  def compact
    estimate = chat.context_estimate
    records = Compaction.records(context_messages.includes(:tool_calls).to_a)
    way, why = Compaction.way(@model, estimate:, records:)
    Rails.logger.info "[rbbot] chat #{chat.id}'s compaction is written #{way}, since #{why}"
    begin
      summarize(way, records)
    rescue RubyLLM::ContextLengthExceededError, RubyLLM::BadRequestError => e
      tokens = (way == :whole) ? estimate : LlmModel.estimate_tokens(records.length)
      raise if way == :pieces || !overflow?(e, tokens)
      following = Compaction::WAYS[Compaction::WAYS.index(way) + 1]
      Rails.logger.info "[rbbot] chat #{chat.id}'s compaction overflowed #{@model.label} written #{way}, so it's written #{following} instead"
      way = following
      @draft = nil
      @compaction.update!(content: "")
      retry
    end
    "idle"
  end

  # The summary, written one way
  def summarize(way, records)
    prompt = Compaction.prompt(@compaction.instructions)
    case way
    when :whole then @llm.add_message(role: :user, content: prompt)
    when :records
      @llm = summarizer_client
      @llm.add_message(role: :user, content: "#{records}\n\n#{prompt}")
    when :pieces then return summarize_in_pieces
    end
    @llm.complete { |chunk| stream(chunk) }
  end

  # A fresh conversation with the model, with no tools, for the summary of
  # a conversation given as text
  def summarizer_client
    self.class.client(@model).with_instructions(instructions).after_message { |message| saved(message) }
  end

  # The summary of a conversation too big for the model even from the
  # records, a piece at a time (see Compaction::Pieces), each by a request
  # of its own. Nothing streams: the compaction has the last summary once
  # it's written.
  def summarize_in_pieces
    pieces = Compaction::Pieces.new(context_messages.includes(:tool_calls).to_a, length: @model.compaction_length, instructions: @compaction.instructions)
    summary = pieces.summarize(overflow: [RubyLLM::ContextLengthExceededError]) do |text|
      raise RubyLLM::CancelledError if @stopped
      @llm = self.class.client(@model).with_instructions(instructions)
      @llm.ask(text).content.to_s
    end
    Rails.logger.info "[rbbot] chat #{chat.id}'s compaction was written in #{pieces.asked} pieces"
    @compaction.update!(content: summary.to_s, llm_model_name: @model.model_id)
  end

  # Whether an error's the model's context overflowing: RubyLLM's own, or
  # a bad request when the estimate's within COMPACTION_RESERVE of the
  # model's length, since a provider may word it otherwise
  def overflow?(error, estimate = chat.context_estimate)
    return true if error.is_a?(RubyLLM::ContextLengthExceededError)
    length = @model&.compaction_length or return false
    error.is_a?(RubyLLM::BadRequestError) && estimate.to_i >= length - LlmModel::COMPACTION_RESERVE
  end

  def unusable_model
    "The chat's model, #{chat.llm_model_name || "none"}, can't be used. Pick another."
  end

  def build_context(model)
    @context = Rbbot::Context.new(host: chat.project.host, directory: chat.project.directory, chat: chat, model: model.model_id, approver: approver,
      lint_mode: model.effective_lint_mode,
      auto: method(:auto_run?), on_output: ->(_stream, text, call_id = nil) { output(text, call_id) })
    @context.activated_skills.merge(chat.activated_skills)
    @context.compaction_check = method(:compaction_check?) unless @compaction
    if chat.environment
      @context.environment = chat.environment
    else
      chat.update!(environment: @context.environment)
    end
  end

  # How a call that needs approval is approved, when the chat isn't on
  # auto-run: by RubyLLM's Tool#ask (see Rbbot::RubyLlmTool)
  def approver
    ->(*) { raise "RubyLlmTool asks through the chat" }
  end

  # Whether the chat's due to be compacted before the model's asked again,
  # once a tool call's come back with result (see Chat#compaction_due?): the
  # last request's prompt and output, as the provider counted them, and the
  # round's results so far, estimated. Calls run at once, on threads of
  # their own, so the round's added to under a lock. Whether the chat's
  # switched on is read afresh, as auto-run is. Once it's due, the reply
  # stops at the end of the round, and the chat's compacted (see #finish).
  def compaction_check?(result)
    characters = @round_lock.synchronize { @round_chars += result.length }
    return true if @compact_due
    threshold = (@model.auto_compact_threshold if Chat.where(id: chat.id).pick(:auto_compact)) or return false
    tokens = (@request_tokens || chat.context_estimate) + LlmModel.estimate_tokens(characters)
    return false if tokens < threshold
    Rails.logger.info "[rbbot] chat #{chat.id}'s next request would be about #{tokens} tokens, over #{threshold}, so it's compacted first"
    @compact_due = true
  end

  # The model's message is in, so a round of its tool calls starts
  def new_round(message)
    @request_tokens = message.context_tokens if message.context_tokens
    @first_request = nil
    @round_lock.synchronize { @round_chars = 0 }
  end

  # About how many tokens the last request sent: the chat as it was, for
  # the reply's first; the request before, as the provider counted it, and
  # the round's results, for the rest
  def request_estimate
    @first_request || (@request_tokens.to_i + LlmModel.estimate_tokens(@round_chars))
  end

  # Whether Ollama answered a request too long for the model from part of
  # it. Its Chat Completions API doesn't refuse one, as its own API does
  # with truncate false, which RubyLLM can't send: it drops the oldest
  # messages that don't fit, keeping the system prompt and the last one,
  # and says so only in the prompt's tokens, which fall far short of what
  # was sent.
  def truncated?(message)
    return false if @compaction || !@model&.model_server&.ollama? || !message.input_tokens
    sent = request_estimate
    sent >= @model.compaction_length && message.input_tokens < sent / 2
  end

  # A reply from part of the conversation isn't kept, and the chat's
  # context overflowed (see #overflowed!)
  def truncated!(message)
    Rails.logger.info "[rbbot] chat #{chat.id}'s request of about #{request_estimate} tokens came back with #{message.input_tokens}, so Ollama dropped some of it"
    discard(message) if message.persisted?
    raise RubyLLM::ContextLengthExceededError, "The conversation's longer than the model's context, so Ollama dropped the start of it."
  end

  # A message of the model's that isn't kept
  def discard(message)
    message.destroy!
    message.broadcast_remove_to(chat)
  end

  # Whether the chat's on auto-run, read afresh at each call that needs
  # approval, so turning it on or off mid-reply counts from the next call
  def auto_run?
    Chat.where(id: chat.id).pick(:auto_run) || false
  end

  def build_client(model)
    self.class.client(model)
      .with_instructions(instructions)
      .with_tools(*(system_prompt.ruby_llm_tools unless @compaction))
      .with_tool_options(concurrency: :threads)
      .tap { |llm| rebuild(llm) }
      .after_message { |message| saved(message) }
      .before_tool_call { |call| running(call) }
      .around_join { |queued, join| joined(queued, join) }
  end

  # What the model's given before the conversation: the instructions, and
  # the tools (see Rbbot::SystemPrompt, which rbbot --system-prompt shows)
  def system_prompt = Rbbot::SystemPrompt.new(@context)

  def instructions = system_prompt.instructions

  # The chat's messages, as RubyLLM takes them, keeping which record is
  # which of its tool calls, whose ids RubyLLM may give new ones. A call
  # without a result is left open only in the last message, where a round
  # is waiting to go on. What's been compacted is left out, and so is the
  # compaction that's being written.
  def rebuild(llm)
    @records = {}
    messages = context_messages.includes(:tool_calls).to_a
    @request_tokens = messages.rfind(&:assistant?)&.context_tokens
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

  # What the model's given of the chat, but the compaction being written
  def context_messages
    messages = chat.messages.in_context
    @compaction ? messages.where.not(id: @compaction.id) : messages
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

  # The message the model's streaming, shown at once, and as it grows. A
  # compaction's summary streams into the compaction, which is shown already.
  def start_draft(llm_model_name, first_token_at: nil)
    @draft = if @compaction
      @compaction.tap { it.update!(llm_model_name: llm_model_name, first_token_at: first_token_at) }
    else
      chat.messages.create!(role: "assistant", llm_model_name: llm_model_name, first_token_at: first_token_at)
    end
    @chunks = 0
    @content = +""
    @thinking = +""
    @broadcast_at = first_token_at || Time.current
    @compaction ? @draft.broadcast_replace : @draft.broadcast_append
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

  # Each message RubyLLM adds: the model's, or a tool's result, after which
  # anything I've queued meanwhile is handed on. (My messages it adds are
  # recorded as they join.)
  def saved(llm_message)
    case llm_message.role
    when :assistant then finish_message(llm_message)
    when :tool then tool_result(llm_message)
    end
    steer_queued
  end

  # Messages I've queued, each handed once to RubyLLM's queue, which gives
  # them to the model with the results of the round of tool calls that's
  # going, or once it's answered, when it goes on to answer them too. One
  # still in RubyLLM's queue when the reply ends, as one waiting on me does,
  # is still queued here (see Chat#send_queued!).
  def steer_queued
    return if @compaction
    @steer_lock.synchronize do
      QueuedMessage.where(chat_id: chat.id).where.not(id: @steering.to_a).order(:id).each do |queued|
        @steering << queued.id
        @llm.queue(queued.content, sender: queued)
      end
    end
  end

  # As RubyLLM gives the model a message I've queued: it's my message in the
  # chat now, or, if I've cancelled it meanwhile, it's withdrawn
  def joined(queued, join)
    chat.steer!(queued.sender) { join.call }
  end

  def finish_message(llm_message)
    streamed = !!(@draft || @compaction)
    message = @draft || @compaction || chat.messages.build(role: "assistant", llm_model_name: @llm.model.id)
    chunks = streamed ? @chunks : 0
    @draft = nil
    message.assign_attributes(content: llm_message.content.to_s, interrupted: llm_message.cancelled?)
    message.thinking = llm_message.thinking.text if llm_message.thinking&.text.present?
    message.assign_attributes(token_stats(llm_message.tokens, chunks, message))
    return truncated!(message) if truncated?(message)
    message.save!
    new_round(message)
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
    prompt = [tokens.input, tokens.cache_read, tokens.cache_write].compact.sum if tokens.input
    streamed = message.last_token_at && message.first_token_at && (message.last_token_at - message.first_token_at)
    {
      input_tokens: prompt, output_tokens: output, cached_tokens: tokens.cache_read,
      context_tokens: (prompt + output.to_i if prompt),
      context_length: (@model || chat.llm_model)&.effective_context_length,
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
    return unless name && @context.skills[name] && Rbbot::Tools.find("activate_skill", @context)
    result = Rbbot::Tools.call("activate_skill", {"name" => name}, @context)
    message = chat.messages.create!(role: "assistant", content: "", llm_model_name: chat.llm_model_name)
    message.tool_calls.create!(call_id: "call_#{SecureRandom.alphanumeric(12)}", name: "activate_skill",
      arguments: {"name" => name}, status: "done", result: result)
    chat.update!(activated_skills: @context.activated_skills.to_a)
    message.broadcast_append
    message
  end

  def running(llm_call)
    call = record_for(llm_call) or return
    start_call(call)
  end

  # A call starting to run, shown with its script's output as it comes.
  # Calls can run at once, so each has its own.
  def start_call(call)
    @context.tool_call_id = call.id
    call.update!(status: "running")
    @output_lock.synchronize { @live[call.id] = {call: call, text: +"", at: Time.current} } if call.name == "execute_ruby"
    call.message.broadcast_replace
  end

  # A running script's output, from the runner's threads, broadcast with
  # its tool call a couple of times a second, the last of it at most. Output
  # that doesn't say which call it's for is the one call's that's running.
  def output(text, call_id = nil)
    @output_lock.synchronize do
      live = call_id ? @live[call_id] : (@live.values.first if @live.size == 1)
      return unless live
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
    call = @records[llm_message.tool_call_id] or return
    end_call(call)
    record_result(call, llm_message.content.to_s)
    count_bad_call(call.result)
  end

  # The call's done running
  def end_call(call)
    @context.end_call(call.id)
    @output_lock.synchronize { @live.delete(call.id) }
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
    bad = result.start_with?("Error:", '{"error":')
    @bad_calls = bad ? @bad_calls.to_i + 1 : 0
    halt("The model made #{BAD_CALLS} bad tool calls in a row, so it was stopped.") if @bad_calls >= BAD_CALLS
  end

  # Stops the model, so the reply fails with failure
  def halt(failure)
    @failure = failure
    @llm.cancel
  end

  def finish(status)
    return finish_compaction if @compaction
    return compact_mid_reply if @compact_due && status == "idle"
    chat.update!(status: status, error: nil)
    chat.broadcast_status
  end

  # The reply stopped at the end of a round of tool calls, as the chat's
  # due to be compacted, which it is now, after which it carries on (see
  # Chat#carry_on!). A round that waits on me still waits, and is checked
  # again when it's run again.
  def compact_mid_reply
    chat.update!(status: "idle", error: nil)
    chat.compact!(trigger: "mid_reply")
  rescue Chat::CompactionError => e
    fail!(e.message)
  end

  # The chat's compacted, once there's a summary to go on from
  def finish_compaction
    return fail!("The model didn't write a summary, so the chat wasn't compacted.") if @compaction.reload.content.blank?
    chat.compacted!(@compaction)
  end

  # The conversation's grown past what the model takes, so it wasn't
  # asked: what streamed is cut short, and calls left open are closed. A
  # chat that compacts by itself is compacted, and carries on (see
  # Chat#carry_on!); one that doesn't fails, saying how to go on.
  def overflowed!(error = nil)
    Rails.logger.info "[rbbot] chat #{chat.id}'s context overflowed #{@model.label}#{": #{error.message}" if error}"
    finish_draft
    chat.close_open_tool_calls("The context overflowed before it ran.")
    chat.reload
    unless chat.auto_compact? && chat.usable_model&.auto_compact?
      return fail!("The chat's too long for #{@model.display_name}. Compact it (⋮ or /compact), or turn on auto-compaction.")
    end
    chat.update!(status: "idle", error: nil)
    chat.compact!(trigger: "overflow")
  rescue Chat::CompactionError => e
    fail!(e.message)
  end

  def interrupt!
    finish_draft
    chat.interrupt!("Stopped.")
    chat.broadcast_status
  end

  def fail!(error)
    finish_draft
    chat.close_open_tool_calls("The reply failed before it ran.", statuses: %w[pending running])
    chat.abandon_compaction!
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
