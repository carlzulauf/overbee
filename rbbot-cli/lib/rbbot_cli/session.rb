module RbbotCli
  # A chat in the terminal: a new one in this directory's project, started
  # with its first message, or one resumed by its slug. The reply runs on
  # overbee, as the web's does; this sends my messages, decisions and Stop
  # through the API, and follows the chat by its events (see Cable). The web
  # can have the same chat open, and leaving leaves the reply going.
  #
  # What's above the region is written once (see Transcript and Screen).
  # Keys, whatever's typed:
  #
  # - Enter sends; while the model works, what's sent is queued, shown
  #   above the input, and goes once it's done. With nothing typed, Enter
  #   runs a call waiting on me. Alt+Enter, Ctrl+J or Shift+Enter is a new
  #   line.
  # - Up, with nothing typed, takes the last queued message back to edit;
  #   otherwise it goes through lines, then my earlier messages
  # - Esc stops the model, or rejects a call waiting on me, with what's
  #   typed as the reason
  # - Ctrl+O hides or shows tool calls and thinking, Ctrl+L writes it all
  #   again at the terminal's width
  # - Ctrl+C clears what's typed, and twice within a second exits; so does
  #   Ctrl+D with nothing typed
  #
  # Commands, typed as the input's last line, aren't sent:
  #
  # - /pry, on its own, opens a REPL in the chat's Ruby process, where its
  #   scripts run (see Repl), until Pry's exit
  # - /attach path uploads a file from here to the project's attachments,
  #   and puts the line that says so in its place, for the model to read
  # - /open ID opens attachment ID's page in the browser, as Ctrl+click on
  #   an attachment:ID link does
  #
  # Other slash commands, as /compact, go to overbee as messages.
  class Session
    DOUBLE_CTRL_C = 1.0
    TICK = 0.1
    # The commands the input's last line can be
    COMMAND = %r{\A/(attach|open)(\s|\z)}
    STATES = {
      "generating" => "working", "waiting" => "waiting on you", "interrupted" => "interrupted", "failed" => "failed", "idle" => nil
    }

    def initialize(client, options:, here:, out: $stdout, err: $stderr, input: $stdin, settings: Settings.new)
      @client = client
      @options = options
      @here = here
      @out = out
      @err = err
      @input = input
      @settings = settings
      @t = Terminal.new(out)
      @messages = {}
      @queued = []
      @live = {}
      @events = Queue.new
      @editor = LineEditor.new
      @committed = []
      @tick = 0
    end

    def run
      raise Error, "A session needs a terminal. rbbot --list and --list-models can be piped." unless @t.tty? && @input.tty?
      prepare
      @highlighter = Highlighter.new(@t, mode: theme)
      @transcript = Transcript.new(@t, @highlighter, show_tools: @settings["show_tools"] == true)
      @transcript.attachments = attachments_url
      @screen = Screen.new(@out, @t)
      @wake_reader, @wake_writer = IO.pipe
      trap_resize
      with_terminal do
        follow if @chat
        loop_keys
      end
    ensure
      @cable&.stop
      say_goodbye
    end

    private

    # The chat to resume, its model switched with --model, or the project a
    # new one goes to
    def prepare
      if @options.resume
        load_chat(@options.resume)
        if @chat["archived"]
          @err.print "#{@chat["title"]} is archived. Unarchive it? [y/N] "
          raise Error, "Left archived." unless @input.gets.to_s.strip.match?(/\Ay/i)
          @chat = @client.patch("/api/chats/#{slug}", {archived: false})["chat"]
        end
        changes = {model: @options.model, effort: @options.effort, auto_run: (true if @options.auto)}.compact
        @chat = @client.patch("/api/chats/#{slug}", changes)["chat"] if changes.any?
        unless @chat["model_usable"]
          raise Error, "This chat's model (#{@chat["model_name"]}) can't be picked any more. Resume it with --model; rbbot --list-models lists them."
        end
      else
        @project = @client.get("/api/project", @here)["project"]
        @model = @options.model || @client.get("/api/models")["models"].find { it["default"] }&.fetch("slug")
        raise Error, "There's no model to pick. Enable one on overbee's Models page." unless @model
      end
    end

    def slug = @chat&.fetch("slug")

    # The project's uploads on overbee, which attachment:ID is under
    def attachments_url
      project = @chat ? @chat["project"] : @project
      return unless project
      escape = ->(part) { part.to_s.b.gsub(/[^A-Za-z0-9._~-]/) { format("%%%02X", it.ord) } }
      "#{@client.origin}/hosts/#{escape.call(project["machine"])}/projects/#{escape.call(project["key"])}/uploads/"
    end

    # /attach or /open, on the input's last line
    def command(text)
      *before, last = text.lines
      name, argument = last.strip.split(/\s+/, 2)
      raise Error, "#{name} needs #{(name == "/attach") ? "a file" : "an attachment's id"}" if argument.to_s.empty?
      if name == "/attach"
        @editor.edit("#{before.join}#{attach(argument)}\n")
      else
        open_attachment(argument)
        @editor.edit(before.join.chomp)
      end
    end

    # The line saying it's attached, once it's uploaded
    def attach(path)
      file = File.expand_path(path)
      raise Error, "There's no file #{path}" unless File.file?(file)
      @notice = "Attaching #{File.basename(file)}…"
      draw
      endpoint = @chat ? "/api/chats/#{slug}/attachments" : "/api/project/attachments"
      attachment = @client.upload(endpoint, file, @chat ? {} : @here)["attachment"]
      @notice = "Attached #{attachment["filename"]} as attachment #{attachment["id"]}"
      attachment["line"]
    end

    def open_attachment(id)
      id = id.strip.delete_prefix("attachment:")
      raise Error, "/open takes an attachment's id, a number" unless id.match?(/\A\d+\z/)
      url = "#{attachments_url}#{id}"
      opener = RUBY_PLATFORM.include?("darwin") ? "open" : "xdg-open"
      Process.detach(Process.spawn(opener, url, in: File::NULL, out: File::NULL, err: File::NULL))
      @notice = "Opened #{url}"
    rescue SystemCallError => e
      raise Error, "Couldn't open #{url}: #{e.message}"
    end

    def load_chat(slug)
      chat = @client.get("/api/chats/#{slug}")["chat"]
      @chat = chat.except("messages", "last_reply")
      @last_reply = chat["last_reply"]
      @queued = chat["queued"] || []
      chat["messages"].each { merge_message(it) }
      @editor.history = @messages.values.select { it["role"] == "user" }.map { it["content"] }
    end

    # Subscribed to its events, which come in on the cable's thread
    def follow
      @cable = Cable.new(@client.origin, @client.token_to_send, slug,
        on_event: ->(event) { push([:event, event]) },
        on_state: ->(state) { push([:cable, state]) }).start
    end

    def push(item)
      @events << item
      @wake_writer.write_nonblock(".", exception: false)
    end

    def with_terminal
      @input.raw do
        @out.write("\e[?2004h")
        draw
        yield
      end
    ensure
      @out.write("\e[?2004l\e[?25h")
      @screen&.clear
    end

    def loop_keys
      keys = Keys.new
      until @leaving
        timeout = keys.pending_escape? ? Keys::ESC_WAIT : TICK
        ready, = IO.select([@input, @wake_reader], nil, nil, timeout)
        if ready&.include?(@input)
          data = @input.read_nonblock(4096, exception: false)
          break if data.nil?
          keys.feed(data).each { key(it) } unless data == :wait_readable
        elsif keys.pending_escape?
          keys.flush.each { key(it) }
        end
        if ready&.include?(@wake_reader)
          @wake_reader.read_nonblock(4096, exception: false)
        end
        handle_events
        @tick += 1 if busy?
        draw if @dirty || busy? || @resized
      end
    end

    def busy? = @chat && %w[generating].include?(@chat["status"]) || @sending

    def key(key)
      @dirty = true
      @ctrl_c_at = nil unless key == :ctrl_c
      case key
      in [:text, text] then @editor.insert(text)
      in [:paste, text] then @editor.insert(text)
      in :enter then enter
      in :newline then @editor.insert("\n")
      in :backspace then @editor.backspace
      in :delete then @editor.delete
      in :left then @editor.left
      in :right then @editor.right
      in :home then @editor.home
      in :end then @editor.end_of_line
      in :word_left then @editor.word_left
      in :word_right then @editor.word_right
      in :kill_line then @editor.kill_line
      in :kill_word then @editor.kill_word
      in :up then up
      in :down then @editor.down
      in :esc then escape
      in :ctrl_o then toggle_tools
      in :ctrl_l then rewrite
      in :ctrl_c then ctrl_c
      in :ctrl_d then (@leaving = true) if @editor.empty?
      else nil
      end
    rescue Error => e
      @notice = e.message
    end

    def ctrl_c
      if @ctrl_c_at && Time.now - @ctrl_c_at < DOUBLE_CTRL_C
        @leaving = true
      else
        @editor.clear
        @ctrl_c_at = Time.now
        @notice = "Ctrl+C again to exit"
      end
    end

    # The CLI's own commands, which aren't sent
    SLASH_COMMANDS = {"/pry" => :pry}

    # Sends what's typed, once the model's done, or runs a call waiting on
    # me, or does a slash command of the CLI's own
    def enter
      text = @editor.text.strip
      if text.empty?
        call = waiting_call and decide(call, "approve")
        return
      end
      if (slash = SLASH_COMMANDS[text])
        @editor.clear
        return send(slash)
      end
      return command(text) if text.lines.last.to_s.match?(COMMAND)
      @sending = true
      draw
      if @chat
        response = @client.post("/api/chats/#{slug}/messages", {content: text})
        if (queued = response["queued_message"])
          @queued += [queued] unless @queued.any? { it["id"] == queued["id"] }
        else
          merge_message(response["message"])
        end
        update_chat(response["chat"])
      else
        body = @here.merge(content: text, model: @model, effort: @options.effort, auto_run: @options.auto || false).compact
        chat = @client.post("/api/chats", body)["chat"]
        @chat = chat.except("messages", "last_reply")
        chat["messages"].each { merge_message(it) }
        follow
      end
      @editor.history << text
      @editor.clear
    ensure
      @sending = false
    end

    # A REPL in the chat's Ruby process, in this terminal, then the chat
    # again as it was. A new session has no chat, so no process, until its
    # first message.
    def pry
      return @notice = "Send a message first: /pry opens a REPL in the chat's Ruby process, once there's a chat" unless @chat
      @screen.clear
      @out.write("\e[?2004l", "Pry in this chat's Ruby process, where its scripts run. exit comes back here; exit! ends the process.\r\n")
      @out.flush
      Repl.new(@client.origin, @client.token_to_send, slug, input: @input, out: @out).run
    rescue Error => e
      @notice = e.message
    ensure
      @out.write("\e[?2004h\r\n")
      trap_resize
      rewrite
    end

    # The last queued message back in the input, cancelled, unless it's
    # been sent already; or else Up as the editor takes it
    def up
      return @editor.up unless @editor.empty? && @queued.any?
      queued = @queued.last
      @client.delete("/api/chats/#{slug}/queued_messages/#{queued["id"]}")
      @queued = @queued.reject { it["id"] == queued["id"] }
      @editor.edit(queued["content"])
    rescue Client::HttpError => e
      @notice = e.message
    end

    def escape
      if (call = waiting_call)
        decide(call, "reject", @editor.text.strip)
        @editor.clear
      elsif @chat && @chat["status"] == "generating"
        update_chat(@client.post("/api/chats/#{slug}/stop")["chat"])
      end
    end

    def decide(call, decision, reason = nil)
      body = (decision == "reject" && !reason.to_s.empty?) ? {reason: reason} : {}
      response = @client.post("/api/chats/#{slug}/tool_calls/#{call["id"]}/#{decision}", body)
      merge_call(response["tool_call"])
    rescue Client::HttpError => e
      @notice = e.message
    end

    # The first call waiting on my decision, in order
    def waiting_call
      return unless @chat && @chat["status"] == "waiting"
      @messages.values.flat_map { it["tool_calls"] }.find { it["status"] == "waiting" && it["decision"].nil? }
    end

    def toggle_tools
      @transcript.show_tools = !@transcript.show_tools
      @settings["show_tools"] = @transcript.show_tools
      rewrite
    end

    # Everything again, from a cleared screen and history
    def rewrite
      @screen.reset
      @committed = []
      @dirty = true
    end

    def handle_events
      until @events.empty?
        kind, value = @events.pop
        @dirty = true
        case kind
        when :cable then cable_state(value)
        when :event then event(value)
        end
      end
    end

    def cable_state(state)
      case state
      when :connected then @connection = nil
      when :connecting, :disconnected then @connection = "reconnecting" if @followed
      when :subscribed
        # What happened before it was, or while it wasn't
        load_chat(slug)
        @followed = true
      when :rejected then @notice = "overbee turned the chat's events away"
      end
    rescue Error => e
      @notice = e.message
    end

    def event(event)
      case event["type"]
      when "message" then merge_message(event["message"])
      when "status"
        update_chat(event["chat"])
        @last_reply = event["last_reply"] if event["last_reply"]
      when "queued"
        @queued = event["queued"] if newer?("queued", event["version"])
      when "output"
        @live[event["tool_call_id"]] = event["output"] if newer?("c#{event["tool_call_id"]}", event["version"], keep: false)
      end
    end

    # The async adapter can deliver out of order: an older record is dropped
    def newer?(key, version, keep: true)
      @versions ||= {}
      return false if version && @versions[key] && version < @versions[key]
      @versions[key] = version if keep && version
      true
    end

    def merge_message(message)
      return unless newer?("m#{message["id"]}", message["version"])
      @messages[message["id"]] = message
      message["tool_calls"].each { @live.delete(it["id"]) unless it["status"] == "running" }
      @messages = @messages.sort_by(&:first).to_h
    end

    def merge_call(call)
      message = @messages.values.find { |candidate| candidate["tool_calls"].any? { it["id"] == call["id"] } } or return
      message["tool_calls"] = message["tool_calls"].map { (it["id"] == call["id"]) ? call : it }
    end

    def update_chat(chat)
      return unless chat && newer?("chat", chat["version"])
      @chat = chat
    end

    def draw
      @dirty = false
      width = @t.width
      units = @transcript.units(@messages.values, @chat, width: width, live: @live, tick: @tick)
      # The final units not written yet, in order, go above for good
      committed_now = []
      units.each_with_index do |unit, index|
        if index < @committed.size
          next if @committed[index] == unit.key
          break
        end
        break unless unit.final
        committed_now.concat(separator(units, index)).concat(unit.lines)
        @committed << unit.key
      end
      live = units.drop(@committed.size).each_with_index.flat_map { |unit, index| separator(units, @committed.size + index) + unit.lines }
      input, cursor = input_box(width)
      queued = @transcript.queued(@queued, width: width)
      queued += [""] if queued.any?
      region = [*live, *("" if live.any? || @committed.any?), *queued, *input, status_line(width)]
      row = region.size - 1 - input.size + cursor[0]
      @screen.draw(committed_now, region, [row, cursor[1]])
      @resized = false
    end

    # A blank line between units, but for one-line tool calls in a row
    def separator(units, index)
      return [] if index.zero?
      (units[index].compact && units[index - 1].compact) ? [] : [""]
    end

    def input_box(width)
      inner = [width - 4, 10].max
      rows, (row, column) = @editor.render(inner)
      placeholder = @editor.empty? && rows == [""]
      border = :gray
      top = @t.paint("╭" + "─" * (inner + 2) + "╮", border)
      bottom = @t.paint("╰" + "─" * (inner + 2) + "╯", border)
      body = rows.map do |line|
        shown = placeholder ? @t.paint(placeholder_text, :gray) : line
        "#{@t.paint("│", border)} #{Terminal.pad(Terminal.truncate(shown, inner), inner)} #{@t.paint("│", border)}"
      end
      [[top, *body, bottom], [row + 1, column + 2]]
    end

    def placeholder_text
      return "Enter runs it, Esc rejects it; or type a reason, or a message instead" if waiting_call
      return "Ask rbbot about #{project_name}…" unless @chat
      return "Message… it's queued until the model's done" if @chat["status"] == "generating"
      "Message…"
    end

    def project_name = (@chat ? @chat.dig("project", "key") : @project["key"])

    def status_line(width)
      project = @chat ? @chat["project"] : @project
      parts = ["#{project["key"]} @#{project["machine"]}"]
      parts << slug if slug
      parts << (@chat ? (@chat["model"] || @chat["model_name"]) : @model)
      parts << "effort #{@chat["effort"]}" if @chat&.dig("claude")
      parts << "Auto" if @chat ? @chat["auto_run"] : @options.auto
      state = if @sending then "#{Transcript::SPINNER[@tick % 10]} sending"
      elsif @connection then @t.paint(@connection, :yellow)
      elsif @chat
        text = STATES.fetch(@chat["status"], @chat["status"])
        case @chat["status"]
        when "generating" then @t.paint("#{Transcript::SPINNER[@tick % 10]} #{text}", :cyan)
        when "waiting" then @t.paint(text, :yellow, :bold)
        when "failed" then @t.paint("failed: #{@chat["error"]}", :red)
        else text
        end
      end
      parts << state if state
      if @last_reply && @last_reply["text"]
        parts << @t.paint(@last_reply["text"], *(@last_reply["context_warning"] ? [:yellow] : []))
      end
      line = " " + parts.compact.join(@t.paint(" · ", :gray))
      if @notice
        line += @t.paint("  #{@notice}", :yellow)
        @notice = nil unless @ctrl_c_at
      end
      Terminal.truncate(line, width)
    end

    def trap_resize
      Signal.trap("WINCH") do
        @resized = true
        @wake_writer.write_nonblock(".", exception: false)
      end
    rescue ArgumentError
      nil
    end

    # The terminal's background, light or dark, by OSC 11, which tmux
    # answers, or RBBOT_THEME, or else dark
    def theme
      return ENV["RBBOT_THEME"].to_sym if %w[light dark].include?(ENV["RBBOT_THEME"])
      answer = +""
      @input.raw do
        @out.write("\e]11;?\e\\")
        @out.flush
        deadline = Time.now + 0.2
        while Time.now < deadline && !answer.match?(/\e\\|\a/)
          ready, = IO.select([@input], nil, nil, deadline - Time.now)
          break unless ready
          answer << @input.read_nonblock(256, exception: false).to_s
        end
      end
      red, green, blue = answer[%r{rgb:(\h+)/(\h+)/(\h+)}, 0]&.then { it.delete_prefix("rgb:").split("/").map { |part| part.to_i(16).fdiv(16**part.size - 1) } }
      return :dark unless red
      (0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.5) ? :light : :dark
    rescue
      :dark
    end

    def say_goodbye
      @err.puts "rbbot --resume #{slug}" if slug && @t&.tty?
    end
  end
end
