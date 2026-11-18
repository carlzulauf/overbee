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
# For now every reply is a new session, of my last message alone, and a call
# that needs approval is rejected unless the chat's on auto-run.
class ClaudeReply < ChatReply
  # What Claude Code puts before the name of each of rbbot's tools
  TOOL_PREFIX = "mcp__rbbot__"
  # How long a tools/call waits for its tool_use to be read, in seconds
  CALL_WAIT = 10
  # How long claude has to exit, once it's done or told to, before it's killed
  STOP_WAIT = 3
  NO_APPROVAL = "Approval for Claude chats isn't built yet; turn on auto-run"

  def initialize(chat)
    super
    @calls = {}
    @calls_lock = Mutex.new
    @call_read = ConditionVariable.new
    @rounds = 0
    @message_ids = []
  end

  # From another thread: stops the script that's running, and claude
  def stop
    @stopped = true
    @context&.stop
    terminate
  end

  private

  def reply
    @model = chat.usable_model or return fail!(unusable_model)
    build_context(@model)
    @tools = Rbbot::Tools.available(@context).map(&:name)
    return interrupt! if @stopped
    @server = Rbbot::McpServer.new(@context, call: method(:call_tool)).start
    converse
  rescue ClaudeCli::Error => e
    fail!(e.message)
  rescue => e
    Rails.logger.error "[rbbot] chat #{chat.id}'s reply failed: #{e.class}: #{e.message}\n#{e.backtrace&.first(10)&.join("\n")}"
    fail!(e.message.presence || e.class.name)
  ensure
    shut_down
  end

  def converse
    start_claude
    send_message
    read_stream
    reap
    conclude
  end

  # Until step 3 builds approval for Claude chats, which has to wait in the
  # MCP server's thread for my answer
  def approver
    chat.auto_run? ? Rbbot::Approval::AUTO : ->(*) { Rbbot::Approval.reject(NO_APPROVAL) }
  end

  def start_claude
    arguments = ClaudeCli.reply_arguments(model: @model.model_id, system_prompt: instructions, socket: @server.path)
    @stdin, @stdout, @stderr, @wait = ClaudeCli.start(@model.model_server.config_dir, arguments, chdir: ClaudeCli.chat_directory(chat.id))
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

  # My message, as one stream-json line. Claude Code goes on to the turn's
  # end with its stdin closed, so it's closed at once.
  def send_message
    @stdin.puts({ type: "user", message: { role: "user", content: first_message } }.to_json)
  rescue Errno::EPIPE
    # claude's gone already, which its stream ending says
  ensure
    @stdin.close
  end

  # What a new session's given. For now that's my last message, and when
  # there are sessions, a new one will have the chat's history before it.
  def first_message
    chat.messages.where(role: "user").last&.content.to_s
  end

  # Until claude's done, or the reply's stopped or failed, when claude is
  # told to go and the rest of what it says doesn't count
  def read_stream
    @stdout.each_line do |line|
      event = parse(line) or next
      record(event)
      break if @result || @failure || @stopped
    end
  end

  def parse(line)
    event = JSON.parse(line)
    event if event.is_a?(Hash)
  rescue JSON::ParserError
    Rails.logger.warn "[rbbot] chat #{chat.id}'s claude wrote a line that isn't JSON: #{line.truncate(200)}"
    nil
  end

  # Anything else, such as rate_limit_event or system/status, isn't used yet
  def record(event)
    case event["type"]
    when "system" then check_init(event) if event["subtype"] == "init"
    when "stream_event" then stream_event(event["event"] || {})
    when "assistant" then assistant(event)
    when "user" then tool_results(event)
    when "result"
      finish_message
      @result = event
    end
  end

  # The session's tools have to be rbbot's and no others, and its key the
  # subscription's, not an API key that would bill tokens
  def check_init(event)
    Rails.logger.info "[rbbot] chat #{chat.id}'s claude is Claude Code #{event["claude_code_version"]}"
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
  def assistant(event)
    message = event["message"] || {}
    blocks = Array(message["content"]).grep(Hash)
    if event["error"]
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
  # a tool that isn't rbbot's means claude has added a tool since init, and
  # a round past ROUNDS is one too many: either stops claude.
  def tool_use(block)
    name = block["name"].to_s.delete_prefix(TOOL_PREFIX)
    unless block["name"] == "#{TOOL_PREFIX}#{name}" && @tools.include?(name)
      return halt("The model called #{block["name"]}, which isn't one of rbbot's tools, so claude was stopped.")
    end
    count_round
    call = @draft.tool_calls.create!(call_id: block["id"], name: name, arguments: block["input"].is_a?(Hash) ? block["input"] : {})
    register_call(block["id"], call.id) unless @failure
  end

  # A round is an API message with tool calls
  def count_round
    return if @round_message_id == @message_id
    @round_message_id = @message_id
    @rounds += 1
    halt(too_many_rounds) if @rounds > ROUNDS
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
    message.save!
    @message_ids << message.id
    chat.update!(last_message_at: Time.current)
    # The MCP server's thread has changed them meanwhile
    message.tool_calls.reset
    message.broadcast_replace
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
  # "Connection closed" when the bridge died, which is stopped.
  def tool_results(event)
    content = event.dig("message", "content")
    return unless content.is_a?(Array)
    content.each do |block|
      next unless block.is_a?(Hash) && block["type"] == "tool_result"
      call = chat.tool_calls.find_by(call_id: block["tool_use_id"].to_s)
      next unless call&.open?
      record_result(call, result_text(block["content"]), status: call.running? ? "stopped" : "done")
    end
  end

  # A list of text blocks, or a string when it's an error
  def result_text(content)
    return content.to_s unless content.is_a?(Array)
    content.filter_map { |block| block["text"] if block.is_a?(Hash) }.join("\n")
  end

  # Claude Code's tools/call, on the MCP server's thread
  def call_tool(name, arguments, meta)
    tool_use_id = meta["claudecode/toolUseId"]
    id = awaited_call(tool_use_id) if tool_use_id
    return unmatched_call(name, tool_use_id) unless id
    call = ToolCall.find(id)
    return "Error: #{name} has been called already." unless call.status == "pending"
    start_call(call)
    result = Rbbot::Tools.call(name, arguments, @context)
    end_call
    record_result(call, result)
    count_bad_call(result)
    result
  rescue
    end_call
    call&.update!(status: "stopped", result: "The tool call failed.") if call&.open?
    raise
  end

  def unmatched_call(name, tool_use_id)
    return "Error: the reply was stopped, so #{name} wasn't run." if @failure || @stopped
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
    return fail!(@failure) if @failure
    return interrupt! if @stopped
    return fail!(ended_early) unless @result
    learn(@result)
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
    text = @result["result"].presence || @api_error_text.presence || "claude's turn ended with #{@result["terminal_reason"]}"
    return text unless @api_error == "authentication_failed"
    server = @model.model_server
    server.refresh
    "#{text.chomp(".")}. To sign in, run #{server.login_command} in a terminal here, then send a message to go on."
  end

  # What the result says of the model and the login: the context the plan
  # gives the model (modelUsage is the whole session's, so only that's read
  # of it), and when the login expires
  def learn(result)
    learn_context_length(result.dig("modelUsage", @model.model_id, "contextWindow"))
    note_login_expiry(result["credential_expires_at"])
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

  # Whatever happened: no call waits, no script runs, claude's gone and
  # reaped, its pipes are closed, and the socket's removed
  def shut_down
    close_calls
    if @wait
      @context&.stop unless @result
      @stdin.close unless @stdin.closed?
      terminate
      @wait.join
      @killer&.join
      @errors&.join(1)
      [@stdout, @stderr].each { |io| io.close unless io.closed? }
    end
    @server&.close
  end
end
