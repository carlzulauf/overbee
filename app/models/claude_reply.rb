# The reply of a model on a Claude server, a subscription, through Claude
# Code's claude in print mode rather than RubyLLM (see ClaudeCli). Claude
# Code runs the loop: it asks the model, calls rbbot's tools over MCP, and
# asks again until the model answers. The reply spawns claude, gives it my
# message, and records what its stream shows as the chat's messages and tool
# calls, as ChatReply does, with rbbot's own tool names, so the page, search
# and figures don't need to know which engine replied, and a chat that moves
# to another model rebuilds from the same records.
#
# Two threads share a reply. This one, the job's, reads the stream, where a
# tool_use becomes a pending ToolCall, registered by Claude's id for it
# (toolu_…). Rbbot::McpServer's thread takes Claude Code's tools/call for
# it, which comes once the tool_use is written but maybe before it's read
# here, so it waits for the registration, then runs the tool and saves what
# came of it. Each looks its records up for itself, rather than share them.
#
# A call that needs my approval waits for it in the MCP server's thread,
# inside Claude Code's tools/call, since the call's in Claude Code's loop,
# which waits on its answer (see #ask_approval). Stop answers it "Stopped",
# and a message of mine instead answers it with the rejection, after which
# this reply goes without a word, as the chat's the next reply's.
#
# claude's stdin stays open while it works, so a message I queue meanwhile
# is written to it as each tool call ends, and Claude Code gives it to the
# model with that round's results, or as a turn of its own once the model's
# answered (see #steer). It says each message back as it's taken in, so the
# reply knows when claude has had everything, and closes its stdin.
#
# A chat keeps its Claude Code session (see Chat), which the next reply on
# the same account resumes, with the chat's model, whichever it is now, so
# switching between Opus and Sonnet keeps it. What the session hasn't seen,
# such as another model's replies while the chat was away, goes before my
# message (see ClaudeHistory). A chat with no session, or one on another
# account, or whose session's file is gone, starts a new session, given the
# whole conversation before my message. Leaving Claude needs nothing: the
# records are complete, and RubyLLM rebuilds from them.
#
# A compaction (see Chat#compact!) resumes the session too, so the model
# summarizes the conversation it has, whole, and asks for the summary as
# my message. Its tools are still offered, since claude's run as for any
# reply, but any call's refused, and none is recorded. Once it's done, the
# chat leaves the session, and the next reply starts a new one, given the
# summary as the conversation before it.
class ClaudeReply < ChatReply
  # What Claude Code puts before the name of each of rbbot's tools
  TOOL_PREFIX = "mcp__rbbot__"
  # How long a tools/call waits for its tool_use to be read, in seconds
  CALL_WAIT = 10
  # How long claude has to exit, once it's done or told to, before it's killed
  STOP_WAIT = 3
  # How long claude has to summarize a piece of a conversation (see
  # Compaction::Pieces), in seconds
  PIECE_TIMEOUT = 600

  def initialize(chat)
    super
    @calls = {}
    @calls_lock = Mutex.new
    @call_read = ConditionVariable.new
    @message_ids = []
    @stdin_lock = Mutex.new
    @steered_ids = []
  end

  # From another thread: stops the script that's running, or answers the
  # call waiting on me "Stopped", and stops claude. A reply that a message
  # of mine has taken the place of is going already, so it isn't stopped,
  # and Stop is the next reply's (see ChatReply.stop).
  def stop
    return false if @superseded
    @stopped = true
    @context&.stop
    terminate
    true
  end

  def awaits_decisions? = true

  private

  def reply
    @compaction = chat.pending_compaction
    @asked = chat.messages.where(role: "user").last unless @compaction
    @model = chat.reply_model or return fail!(unusable_model)
    build_context(@model)
    # Claude Code gives the model the images in MCP results, and names
    # rbbot's tools as an MCP server's, as the prompt then does too
    @context.images = true
    @context.claude = true
    @tools = Rbbot::Tools.available(@context).map(&:name)
    return interrupt! if @stopped
    @activation = activate_typed_skill unless @compaction
    @server = Rbbot::McpServer.new(@context, call: method(:call_tool)).start
    converse
  rescue ClaudeCli::Error => e
    fail!(e.message)
  rescue => e
    Rails.logger.error "[rbbot] chat #{chat.id}'s reply failed: #{e.class}: #{e.message}\n#{e.backtrace&.first(10)&.join("\n")}"
    fail!(e.message.presence || e.class.name)
  ensure
    shut_down
    keep_session
  end

  # The reply's other threads are done with before it concludes, so what a
  # call that was in progress recorded stands, and only what's left open is
  # closed. A session claude can't find, though its file was there, is
  # started again as a new one.
  #
  # A compaction's summary is written however the conversation fits the
  # model (see Compaction.way): whole, by resuming the session; or else from
  # the records, in a new one; or else in pieces, each falling back to the
  # next when claude finds the prompt too long.
  def converse
    @way = compaction_way if @compaction
    return summarize_in_pieces if @way == :pieces
    @resumed = resumable_session unless @way == :records
    run_claude
    if lost_session?
      Rails.logger.warn "[rbbot] chat #{chat.id}'s claude couldn't find session #{@resumed}, so a new one starts with the chat's history"
      @resumed = @result = nil
      close_claude
      run_claude
    end
    while compaction_overflowed?
      following = Compaction::WAYS[Compaction::WAYS.index(@way) + 1]
      Rails.logger.info "[rbbot] chat #{chat.id}'s compaction was too long for #{@model.label} written #{@way}, so it's written #{following} instead"
      @way = following
      @resumed = @result = nil
      close_claude
      return summarize_in_pieces if @way == :pieces
      run_claude
    end
    shut_down
    conclude
  end

  # How the compaction's summary is to be written, as Compaction.way says
  def compaction_way
    estimate = chat.context_estimate
    @records = Compaction.records(context_messages.includes(:tool_calls).to_a)
    way, why = Compaction.way(@model, estimate:, records: @records)
    Rails.logger.info "[rbbot] chat #{chat.id}'s compaction is written #{way}, since #{why}"
    way
  end

  # claude found the prompt for the summary more than the model takes
  def compaction_overflowed?
    @compaction && blocking_limit? && !@stopped && !@failure
  end

  # claude didn't ask the model, since the prompt's more than it takes
  def blocking_limit?
    @result&.dig("terminal_reason") == "blocking_limit"
  end

  # The summary of a conversation too big for the model even from the
  # records, a piece at a time (see Compaction::Pieces), each asked of
  # claude on its own, with no session. Nothing streams: the compaction has
  # the last summary once it's written.
  def summarize_in_pieces
    shut_down
    pieces = Compaction::Pieces.new(context_messages.includes(:tool_calls).to_a, length: @model.compaction_length, instructions: @compaction.instructions)
    summary = catch(:stopped) do
      pieces.summarize(overflow: [ClaudeCli::TooLong]) do |text|
        throw :stopped if @stopped
        ClaudeCli.ask(@model.model_server.config_dir, model: @model.model_id, prompt: text, system_prompt: instructions, timeout: PIECE_TIMEOUT)
      end
    end
    return interrupt! if @stopped
    Rails.logger.info "[rbbot] chat #{chat.id}'s compaction was written in #{pieces.asked} pieces"
    @compaction.update!(content: summary.to_s, llm_model_name: @model.model_id)
    finish("idle")
  end

  def run_claude
    start_claude
    send_message
    read_stream
    reap
  end

  # The chat's session, if this reply can resume it: one of this account's,
  # whose file claude still has
  def resumable_session
    id = chat.claude_session_id
    server = @model.model_server
    return unless id.present? && chat.claude_session_message_id && chat.claude_model_server_id == server.id
    return id if File.exist?(ClaudeCli.session_path(server.config_dir, directory, id))
    Rails.logger.info "[rbbot] chat #{chat.id}'s session #{id} is gone from #{server.config_dir}, so a new one starts with the chat's history"
    nil
  end

  # A resumed session that claude couldn't find says so in a result, with
  # no init, and without asking the model
  def lost_session?
    return false unless @resumed && !@session_id && @result && !@stopped && !@failure
    Array(@result["errors"]).any? { |error| error.to_s.start_with?("No conversation found") }
  end

  # The session claude said it was in, whatever came of the reply, since its
  # file is there to resume even when the turn didn't finish, kept with its
  # account and the last message it's seen: this reply's last, or else the
  # skill my message activated, or my message. It's kept at init, and as
  # each message starts, too, so a restart mid-reply, which never gets to
  # the end, doesn't leave the next reply to tell the session what it has.
  #
  # A new session's API-equivalent cost starts again (see note_cost).
  #
  # A compaction leaves the chat's session as it was: once it's done, the
  # chat has none (see Chat#compacted!), and if it isn't, the session the
  # chat had is still the one to resume.
  def keep_session
    return unless @session_id && !@compaction
    seen = [@asked&.id, @activation&.id, @last_message_id, @last_replayed_id].compact.max
    columns = {claude_session_id: @session_id, claude_model_server_id: @model.model_server_id, claude_session_message_id: seen}
    columns[:claude_session_cost_usd] = nil unless @session_id == chat.claude_session_id
    chat.update_columns(columns)
  end

  def directory
    @directory ||= ClaudeCli.chat_directory(chat.id)
  end

  # Unless the chat's on auto-run at the call (see ChatReply#auto_run?)
  def approver = method(:ask_approval)

  def start_claude
    arguments = ClaudeCli.reply_arguments(model: @model.model_id, effort: chat.effort, system_prompt: instructions, socket: @server.path, session_id: @resumed)
    @stdin, @stdout, @stderr, @wait = ClaudeCli.start(@model.model_server.config_dir, arguments, chdir: directory)
    @stdin_lock.synchronize do
      @written = []
      @replayed = 0
    end
    @errors = Thread.new do
      Thread.current.report_on_exception = false
      last_line(@stderr)
    end
    # Stop may have come before there was anything to stop
    terminate if @stopped
  end

  # The last line claude wrote to stderr, which says why, if it failed
  def last_line(io)
    io.each_line.inject(nil) { |last, line| line.strip.presence || last }
  rescue IOError
    nil
  end

  # My message. claude's stdin is left open for any I queue meanwhile, and
  # closed once it's had them all (see #another_turn?).
  def send_message
    write_message(with_images(first_message, @asked&.content), @asked&.id)
  rescue Errno::EPIPE, IOError
    # claude's gone already, which its stream ending says
  end

  # A message of mine as the model's given it: its text, and after it, the
  # images it says I attached (Attachments::ATTACHED), each after a line
  # naming it, for the model to look at without reading them first. An
  # attachment that isn't an image the model can be shown, such as a log
  # or one too big, stays a line in the text, for it to read_attachment.
  def with_images(text, mine)
    images = Attachments.new(chat.project).attached(mine).filter_map do |upload|
      image = Attachments.image(upload)
      [upload, image] if image.is_a?(Rbbot::Image)
    rescue SystemCallError
      nil
    end
    return text if images.empty?
    [{type: "text", text: text}] + images.flat_map do |upload, image|
      [{type: "text", text: "#{image}, attached as #{Attachments.reference(upload)}:"},
        {type: "image", source: {type: "base64", media_type: image.media_type, data: image.data}}]
    end
  end

  # A message of mine, as one stream-json line, noted with its record's id,
  # to be matched with claude saying it back (see #replayed)
  def write_message(content, message_id)
    @stdin_lock.synchronize do
      raise IOError, "claude's stdin is closed" if @stdin.closed?
      @stdin.puts({type: "user", message: {role: "user", content: content}}.to_json)
      @stdin.flush
      @written << message_id
    end
  end

  # A control request, such as an interrupt, as one stream-json line. Its
  # control_response isn't needed.
  def write_control(**request)
    @stdin_lock.synchronize do
      raise IOError, "claude's stdin is closed" if @stdin.closed?
      @stdin.puts({type: "control_request", request_id: "req_#{SecureRandom.hex(6)}", request: request}.to_json)
      @stdin.flush
    end
  end

  def close_stdin
    @stdin_lock.synchronize { @stdin.close unless @stdin.closed? }
  end

  # Messages I've queued, written to claude where the model can take them:
  # as a tool call ends, when Claude Code gives them to the model with the
  # round's results, or once it's answered, when it answers them in another
  # turn. Each is my message in the chat once it's written, and noted, so
  # it doesn't count as one that came instead of an answer (see
  # #superseded?); one claude can't be given stays queued. Says whether it
  # wrote any.
  def steer
    return false if @compaction || @compact_due || @failure || @stopped || superseded?
    QueuedMessage.where(chat_id: chat.id).order(:id).to_a.count do |queued|
      Chat.find(chat.id).steer!(queued) do |message|
        write_message(with_images(queued.content, queued.content), message.id)
        @stdin_lock.synchronize { @steered_ids << message.id }
      end
    end.positive?
  rescue Errno::EPIPE, IOError
    false
  end

  # claude has taken in the next message written to it, and said it back
  def replayed
    @last_replayed_id = @stdin_lock.synchronize do
      @replayed += 1
      @written[@replayed - 1]
    end || @last_replayed_id
  end

  # Whether claude has a message written to it that it hasn't taken in yet
  def awaiting_replay?
    @stdin_lock.synchronize { @replayed < @written.size }
  end

  # Once a turn's done, claude goes on to another if it's been given a
  # message it hasn't taken in, as one written as the model answered is, or
  # one's been queued since. Otherwise it's done, and the reply closes its
  # stdin, so it exits.
  def another_turn?
    return false if @failure || @stopped || @superseded || @compact_due || !@session_id
    return false if @result["is_error"] || @result["terminal_reason"] != "completed"
    awaiting_replay? || steer
  end

  # My message, after what the session hasn't seen of the chat, and the
  # skill my message activated, if it did; or, compacting, the request for
  # the summary
  def first_message
    if @compaction
      conversation = (@way == :records) ? @records.presence : carried_over
      return [conversation, Compaction.prompt(@compaction.instructions)].compact.join("\n\n")
    end
    [carried_over, typed_skill, @asked&.content.to_s].compact.join("\n\n")
  end

  # For a session resumed, what's been said since it was last in use; for a
  # new one, the whole conversation before my message. Only my message, and
  # the skill it activated, come after it, and they're given apart. What's
  # been compacted isn't given, nor is the compaction being written.
  def carried_over
    before = context_messages.includes(:tool_calls)
    before = before.where(id: ...@asked.id) if @asked
    return ClaudeHistory.previous_conversation(before) unless @resumed
    ClaudeHistory.conversation_since(before.where(id: (chat.claude_session_message_id + 1)..))
  end

  # A skill I typed as /name, which ChatReply#activate_typed_skill recorded
  # as a call of activate_skill, so the page shows it as it does for any
  # chat. Claude's session can't be given a call the model didn't make, so
  # the call's result goes in my message instead: the same <skill_content>
  # block the model reads when it activates one itself, after a line saying
  # I've done it, so it doesn't again.
  def typed_skill
    call = @activation&.tool_calls&.first or return
    "I activated the #{call.arguments["name"]} skill for this message, which gave:\n\n#{call.result.to_s.strip}"
  end

  # Until claude's done, with its last turn, or the reply's stopped or
  # failed, when claude is told to go and the rest of what it says doesn't
  # count. Once a message of mine has come instead of an answer, claude's
  # stopped as soon as it has the rejection, which the next tool result it
  # writes is, so its session keeps it, but the model can't go on with the
  # turn: anything of the model's after it isn't recorded.
  def read_stream
    @stdout.each_line do |line|
      break if @failure || @stopped
      event = parse(line) or next
      return terminate if @superseded && event["type"].in?(%w[stream_event assistant])
      record(event)
      break if @failure || @stopped || (event["type"] == "result" && !another_turn?)
      return terminate if @superseded && event["type"] == "user"
    end
  ensure
    close_stdin
  end

  def parse(line)
    event = JSON.parse(line)
    event if event.is_a?(Hash)
  rescue JSON::ParserError
    Rails.logger.warn "[rbbot] chat #{chat.id}'s claude wrote a line that isn't JSON: #{line.truncate(200)}"
    nil
  end

  # Anything else, such as most of system/status, isn't used
  def record(event)
    case event["type"]
    when "system"
      check_init(event) if event["subtype"] == "init"
      notice_compaction(event)
    when "rate_limit_event" then rate_limit(event["rate_limit_info"])
    when "stream_event" then stream_event(event["event"] || {})
    when "assistant" then assistant(event)
    when "user" then event["isReplay"] ? replayed : tool_results(event)
    when "result"
      finish_message
      @result = event
    end
  end

  # The session's tools have to be rbbot's and no others, and its key the
  # subscription's, not an API key that would bill tokens
  def check_init(event)
    @claude_code_version = event["claude_code_version"]
    Rails.logger.info "[rbbot] chat #{chat.id}'s claude is Claude Code #{@claude_code_version}"
    @session_id = event["session_id"].presence
    keep_session
    expected = @tools.map { |name| "#{TOOL_PREFIX}#{name}" }
    tools = Array(event["tools"])
    if event["apiKeySource"] != "none"
      halt("An API key reached claude (its apiKeySource was #{event["apiKeySource"].inspect}), which would bill tokens rather than the subscription, so it was stopped.")
    elsif (unexpected = tools - expected).any?
      halt("claude offered the model tools that aren't rbbot's (#{unexpected.join(", ")}), so it was stopped.")
    elsif (missing = expected - tools).any?
      halt("claude didn't offer the model rbbot's #{missing.map { |tool| tool.delete_prefix(TOOL_PREFIX) }.join(", ")}, so it was stopped.")
    end
  end

  # Claude Code's own compaction is switched off (see ClaudeCli::REPLY_ENV),
  # so one that happens anyway, as when an update renames the switch, is
  # only logged, for me to see to, and the reply goes on as if it hadn't:
  # its summary's user event is passed over as any other that isn't a
  # replay or a tool's result is
  def notice_compaction(event)
    compacting = event["subtype"] == "compact_boundary" || (event["subtype"] == "status" && event["status"] == "compacting")
    return unless compacting
    Rails.logger.warn "[rbbot] chat #{chat.id}'s claude (Claude Code #{@claude_code_version || "of an unknown version"}) " \
      "compacted its session in spite of DISABLE_AUTO_COMPACT (#{event["subtype"]}#{" #{event["compact_metadata"].to_json}" if event["compact_metadata"]})"
  end

  # The subscription's usage windows, once a turn, kept on the server. A
  # limit that's been hit stops claude, since the model can't be asked
  # again until the window resets.
  def rate_limit(info)
    return unless info.is_a?(Hash)
    server = @model.model_server
    server.note_usage_limits(info)
    halt(limit_reached(server.usage_limits)) if info["status"] == "rejected"
  end

  # Which window, and when it resets, in my time
  def limit_reached(limits)
    resets_at = Time.zone.parse(limits["resets_at"]) if limits["resets_at"]
    window = ModelServer::UsageWindow.new(name: limits["window"].presence || "usage", used: 1.0, resets_at: resets_at, status: "rejected")
    "Claude's #{window.name.tr("_", "-")} limit has been reached. It resets #{window.resets_in_words}: send a message then to go on."
  end

  def stream_event(event)
    case event["type"]
    when "message_start" then begin_message(event.dig("message", "id"), event.dig("message", "usage"), streamed: true)
    when "content_block_start" then block_started(event["content_block"] || {})
    when "content_block_delta" then delta(event["delta"] || {})
    # The message's final usage, where the assistant events' is partial
    when "message_delta" then @usage = event["usage"] if event["usage"]
    when "message_stop" then finish_message
    end
  end

  # An API message of the model's, streamed into a draft as ChatReply's are.
  # Its first token is its message_start, the API stream's first event,
  # since Claude Code passes a short message's text on in a burst, which
  # would make the rate from the first text to the last a nonsense.
  def begin_message(id, usage, streamed: false)
    finish_message
    start_draft(@model.model_id, first_token_at: (Time.current if streamed))
    @last_message_id = @draft.id
    keep_session
    @message_id = id
    @usage = usage
    @texts = []
    @thinkings = []
  end

  # Text after a tool call, say, is a paragraph of its own
  def block_started(block)
    @content << "\n\n" if @draft && block["type"] == "text" && @content.present?
  end

  # A tool call's arguments streaming count as tokens coming, for the rate
  def delta(delta)
    return unless @draft
    case delta["type"]
    when "text_delta" then add_to_draft(content: delta["text"].to_s)
    when "thinking_delta" then add_to_draft(thinking: delta["thinking"].to_s)
    when "input_json_delta" then add_to_draft
    end
  end

  # The API message, once per content block, the same message each time.
  # claude's own error (signed out, say) comes as one too, unstreamed, which
  # isn't the model's, so it's kept for the chat's error rather than shown.
  # So does claude's "Prompt is too long", as a message of a <synthetic>
  # model, when it didn't ask the model at all (see #blocking_limit?).
  def assistant(event)
    message = event["message"] || {}
    blocks = Array(message["content"]).grep(Hash)
    if event["error"] || message["model"] == "<synthetic>"
      @api_error = event["error"]
      @api_error_text = blocks.filter_map { |block| block["text"] }.join("\n")
      return
    end
    begin_message(message["id"], message["usage"]) unless @draft && @message_id == message["id"]
    blocks.each do |block|
      case block["type"]
      when "text" then @texts << block["text"].to_s
      when "thinking" then @thinkings << block["thinking"].to_s
      when "tool_use" then tool_use(block)
      end
    end
  end

  # A call the model makes, saved pending for the MCP server to run. One of
  # a tool that isn't rbbot's means claude has added a tool since init, which
  # stops claude. One by an rbbot tool's bare name, without Claude Code's
  # prefix, as models sometimes write it, isn't: Claude Code has no tool by
  # that name (init said so), so it runs nothing, and answers "No such tool
  # available", which the model reads and calls it again by its full name.
  # It isn't recorded, since nothing ran.
  def tool_use(block)
    return if @compaction
    name = block["name"].to_s.delete_prefix(TOOL_PREFIX)
    if block["name"] == name && @tools.include?(name)
      return Rails.logger.warn("[rbbot] chat #{chat.id}'s model called #{name} without #{TOOL_PREFIX}, which Claude Code refuses")
    end
    unless block["name"] == "#{TOOL_PREFIX}#{name}" && @tools.include?(name)
      return halt("The model called #{block["name"]}, which isn't one of rbbot's tools, so claude was stopped.")
    end
    call = @draft.tool_calls.create!(call_id: block["id"], name: name, arguments: block["input"].is_a?(Hash) ? block["input"] : {})
    register_call(block["id"], call.id) unless @failure
  end

  # The API message, whole: its text and thinking as its assistant events
  # gave them, or else as they streamed, and its figures from the final usage
  def finish_message
    message = @draft or return
    @draft = nil
    message.content = @texts.any? ? @texts.join("\n\n") : @content
    message.thinking = (@thinkings.any? ? @thinkings.join("\n\n") : @thinking).presence
    message.interrupted = false
    message.assign_attributes(token_stats(tokens(@usage), @chunks, message))
    return discard(message) if @interrupt_written && message.content.blank? && message.thinking.blank? && message.tool_calls.none?
    message.interrupted = true if @interrupt_written
    message.save!
    new_round(message)
    @message_ids << message.id
    chat.update!(last_message_at: Time.current)
    # The MCP server's thread has changed them meanwhile
    message.tool_calls.reset
    message.broadcast_replace
  end

  # A message of the model's that the interrupt cut off before it said
  # anything (see #interrupt_for_compaction), which isn't kept
  def discard(message)
    message.destroy!
    message.broadcast_remove_to(chat)
  end

  # The API's usage as ChatReply#token_stats takes it
  def tokens(usage)
    usage ||= {}
    RubyLLM::Tokens.new(input: usage["input_tokens"], output: usage["output_tokens"],
      cache_read: usage["cache_read_input_tokens"], cache_write: usage["cache_creation_input_tokens"])
  end

  # Each result Claude Code gave the model. The MCP server has saved those of
  # the calls it ran. One it didn't run is Claude Code's own: a call it
  # refused, which is done with what the model read, or one cut short, as by
  # "Connection closed" when the bridge died, or one it gave up waiting on
  # my approval for, which are stopped. The approval sees that, and rejects.
  def tool_results(event)
    content = event.dig("message", "content")
    return unless content.is_a?(Array)
    content.each do |block|
      next unless block.is_a?(Hash) && block["type"] == "tool_result"
      call = chat.tool_calls.find_by(call_id: block["tool_use_id"].to_s)
      next unless call&.open?
      record_result(call, result_text(block["content"]), status: call.pending? ? "done" : "stopped")
    end
    interrupt_for_compaction if @compact_due
  end

  # Once the chat's due to be compacted (see ChatReply#compaction_check?),
  # and the round's results have all been given back, claude's told to stop
  # the turn there, before the model's next message, which may have started
  # to stream by then (see #finish_message). Its session's kept, and the
  # summary's written by resuming it (see #conclude).
  def interrupt_for_compaction
    return if @interrupt_written || chat.tool_calls.where(status: ToolCall::OPEN).exists?
    write_control(subtype: "interrupt")
    @interrupt_written = true
    Rails.logger.info "[rbbot] chat #{chat.id}'s claude was interrupted, to compact the chat"
  rescue Errno::EPIPE, IOError
    # claude's gone already, which its stream ending says
  end

  # A list of text blocks, or a string when it's an error
  def result_text(content)
    return content.to_s unless content.is_a?(Array)
    content.filter_map { |block| block["text"] if block.is_a?(Hash) }.join("\n")
  end

  # Claude Code's tools/call, on the MCP server's thread. A call that's been
  # closed meanwhile, as one waiting on me is by a message of mine instead,
  # keeps what closed it, which is what the model reads or the reply ends
  # with. One whose tool came back after Stop never reached the model.
  # What I've queued meanwhile is written to claude before the result's
  # given back, so the model has it with the round's results.
  def call_tool(name, arguments, meta)
    return "Error: the chat is being compacted, so no tools can be called. Reply with the summary alone." if @compaction
    tool_use_id = meta["claudecode/toolUseId"]
    id = awaited_call(tool_use_id) if tool_use_id
    return unmatched_call(name, tool_use_id) unless id
    call = ToolCall.find(id)
    return "Error: #{name} has been called already." unless call.status == "pending"
    start_call(call)
    result = Rbbot::Tools.call(name, arguments, @context)
    end_call(call)
    return result unless call.reload.open?
    # An image's recorded as its line of text
    record_result(call, result.to_s, status: @stopped ? "stopped" : "done")
    count_bad_call(result.to_s)
    compaction_check?(result.to_s)
    steer
    result
  rescue
    end_call(call) if call
    call&.update!(status: "stopped", result: "The tool call failed.") if call&.reload&.open?
    raise
  end

  # The approver, unless the chat's on auto-run at the call, on the MCP server's
  # thread, inside the call's tools/call: the call waits with its question,
  # and the chat on me, until I decide, or Stop, or the call's closed by
  # something else, which its result says: a message of mine instead, or
  # Claude Code giving up on it. One still waiting when this ends, however
  # it ends, won't run.
  def ask_approval(kind, payload, context)
    call = ToolCall.find(context.tool_call_id)
    # The chat first, so a call that's shown waiting is in a chat that is.
    # A call closed meanwhile is told so at the first poll.
    Chat.find(chat.id).await_approval!
    ToolCall.where(id: call.id, status: "running")
      .update_all(status: "waiting", question: Rbbot::RubyLlmTool.question(kind, payload), updated_at: Time.current)
    call.message.broadcast_replace
    # I may be away for hours, so the connection the MCP server checked out
    # for the call goes back to the pool meanwhile, and each poll takes one
    # for its query alone
    ActiveRecord::Base.connection_pool.release_connection
    Rbbot::Approval.poll(context) { answer(call.id) }
  ensure
    stop_waiting(call.id) if call
  end

  # My decision, which the call goes on running with, or the rejection a
  # call closed meanwhile is given, or nil while it waits
  def answer(call_id)
    call = ToolCall.find(call_id)
    return closed(call) unless call.waiting?
    return unless call.decision
    return closed(call.reload) if ToolCall.where(id: call_id, status: "waiting").update_all(status: "running", updated_at: Time.current).zero?
    going_on(call)
    (call.decision == "run") ? Rbbot::Approval.approve : Rbbot::Approval.reject(call.reason)
  end

  # A message of mine instead takes the chat for the next reply, so this
  # one's done, and leaves the chat's status alone. Any other way, the turn
  # goes on.
  def closed(call)
    superseded? ? close_calls : going_on(call)
    Rbbot::Approval.reject(call.result)
  end

  def going_on(call)
    call.reload.message.broadcast_replace
    Chat.find(chat.id).answered!
  end

  def stop_waiting(call_id)
    stopped = ToolCall.where(id: call_id, status: "waiting").update_all(status: "stopped", result: "Stopped before it ran.", updated_at: Time.current)
    ToolCall.find(call_id).message.broadcast_replace if stopped.positive?
  end

  # Whether a message of mine has come since the one this reply answers,
  # which only a message sent while a call waited on me can be, since one
  # sent while the reply's going is queued, and those this reply gave the
  # model as it went don't count. Once it has, it has.
  def superseded?
    @superseded ||= !!@asked && Message.where(chat_id: chat.id, role: "user", id: (@asked.id + 1)..)
      .where.not(id: @stdin_lock.synchronize { @steered_ids.dup }).exists?
  end

  def unmatched_call(name, tool_use_id)
    return "Error: the reply was stopped, so #{name} wasn't run." if @failure || @stopped || @superseded
    Rails.logger.error "[rbbot] chat #{chat.id}'s claude called #{name} (#{tool_use_id || "with no id"}), which its stream didn't have in #{CALL_WAIT}s"
    "Error: #{name} couldn't be matched to a call of the model's, so it wasn't run."
  end

  # The reader's side of the calls: each tool_use's ToolCall, as it's read
  def register_call(tool_use_id, call_id)
    @calls_lock.synchronize do
      @calls[tool_use_id] = call_id
      @call_read.broadcast
    end
  end

  # The MCP server's side: the ToolCall's id once the reader has saved it,
  # or nil if that's not in CALL_WAIT, or there'll be no more
  def awaited_call(tool_use_id)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + CALL_WAIT
    @calls_lock.synchronize do
      loop do
        return if @calls_closed
        return @calls[tool_use_id] if @calls.key?(tool_use_id)
        left = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        return if left <= 0
        @call_read.wait(@calls_lock, left)
      end
    end
  end

  # Calls waiting to be read stop waiting, and none will be run
  def close_calls
    @calls_lock.synchronize do
      @calls_closed = true
      @call_read.broadcast
    end
  end

  # Stops claude, from either thread, so the reply fails with failure
  def halt(failure)
    @failure ||= failure
    close_calls
    terminate
  end

  # TERM to claude's process group, the bridge and all, and KILL if it's
  # still there STOP_WAIT later
  def terminate
    wait = @wait or return
    return unless wait.alive?
    signal("TERM")
    @killer ||= Thread.new { signal("KILL") unless wait.join(STOP_WAIT) }
  end

  def signal(name)
    Process.kill(name, -@wait.pid)
  rescue Errno::ESRCH, Errno::EPERM
    # it's gone
  end

  # claude exits once its turn's done, or it's told to. One that doesn't is
  # killed.
  def reap
    terminate unless @wait.join(STOP_WAIT)
    @status = @wait.value
  end

  def conclude
    return end_quietly if superseded?
    return fail!(@failure) if @failure
    return interrupt! if @stopped
    return fail!(ended_early) unless @result
    learn(@result)
    return overflowed! if blocking_limit? && !@compaction
    # interrupted, or done anyway, once the chat was due to be compacted
    return compact_mid_reply if @compact_due
    return fail!(result_error) if @result["is_error"] || @result["terminal_reason"] != "completed"
    finish("idle")
  end

  # A stream that ends before its result, with why if claude said
  def ended_early
    how = @status.signaled? ? "was killed by SIG#{Signal.signame(@status.termsig)}" : "exited with status #{@status.exitstatus}"
    error = @errors.join(1)&.value
    "claude #{how} before it finished#{": #{error}" if error}"
  end

  # Fails on is_error or terminal_reason, never subtype, which is "success"
  # even signed out. A login that's failed asks auth status again, so the
  # server's page shows it, and the error says how to sign in.
  def result_error
    text = @result["result"].presence || @api_error_text.presence || Array(@result["errors"]).join(" ").presence ||
      "claude's turn ended with #{@result["terminal_reason"]}"
    return text unless @api_error == "authentication_failed"
    server = @model.model_server
    server.refresh
    "#{text.chomp(".")}. To sign in, run #{server.login_command} in a terminal here, then send a message to go on."
  end

  # What the result says of the model, the login and the cost: the context
  # the plan gives the model (modelUsage is the whole session's, so only
  # that's read of it), when the login expires, and what the reply would
  # have cost on the API
  def learn(result)
    learn_context_length(result.dig("modelUsage", @model.model_id, "contextWindow"))
    note_login_expiry(result["credential_expires_at"])
    note_cost(result["total_cost_usd"])
  end

  # total_cost_usd is the session's so far, across resumes, as modelUsage
  # is, so the chat keeps it, and the reply's is what it's grown by, kept on
  # the reply's last message. A run that never got to its result, killed or
  # superseded, leaves its cost to the next reply's. A result that didn't
  # ask the model says 0, which counts for nothing.
  def note_cost(total)
    return unless total.is_a?(Numeric) && total.positive?
    cost = total - chat.claude_session_cost_usd.to_f
    chat.update_columns(claude_session_cost_usd: total)
    Message.where(id: @last_message_id).update_all(api_cost_usd: cost) if @last_message_id && cost.positive?
  end

  # Kept as an Ollama model's learned length is, which a refresh keeps, and
  # given to this reply's messages, whose figures went before it
  def learn_context_length(window)
    return unless window.is_a?(Integer) && window.positive? && window != @model.context_length
    @model.update!(context_length: window)
    Message.where(id: @message_ids).update_all(context_length: @model.effective_context_length)
  end

  def note_login_expiry(expires_at)
    server = @model.model_server
    return if expires_at.blank? || server.account.nil? || server.account["loginExpiresAt"] == expires_at
    server.update_columns(account: server.account.merge("loginExpiresAt" => expires_at))
  end

  # A message of mine came instead of an answer, and the chat's the next
  # reply's: this one's records are closed, but the chat's status, and the
  # error, are left alone
  def end_quietly
    finish_draft
    chat.close_open_tool_calls("I sent a message instead of answering.")
  end

  # However the reply ends, a call still waiting on me can't be answered
  def interrupt!
    return end_quietly if superseded?
    chat.close_open_tool_calls("Stopped before it ran.", statuses: %w[waiting])
    super
  end

  def overflowed!(error = nil)
    return end_quietly if superseded?
    chat.close_open_tool_calls("The context overflowed before it ran.", statuses: %w[waiting])
    super
  end

  def fail!(error)
    return end_quietly if superseded?
    chat.close_open_tool_calls("The reply failed before it ran.", statuses: %w[waiting])
    super
  end

  # Whatever happened: no call waits, no script runs, claude's gone and
  # reaped, its pipes are closed, and the socket's removed. Twice is once.
  def shut_down
    close_calls
    @context&.stop if @wait && !@result
    close_claude
    @server&.close
  end

  # claude's gone and reaped, and its pipes are closed, so another can start
  def close_claude
    return unless @wait
    close_stdin
    terminate
    @wait.join
    @killer&.join
    @killer = nil
    @errors&.join(1)
    [@stdout, @stderr].each { |io| io.close unless io.closed? }
  end
end
