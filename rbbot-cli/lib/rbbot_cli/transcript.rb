module RbbotCli
  # A chat as lines for the terminal, in units: my messages, the blocks of
  # the model's, its thinking, and its tool calls, in order. A unit that
  # can't change any more is final, and once every unit before it is too,
  # it's written above the live region for good (see Session), so tmux's
  # history has it. The rest are redrawn as they change.
  #
  # Tool calls are one line each, hidden, or shown whole (Ctrl+O) with the
  # script highlighted, the linter's corrections and the output; the
  # model's thinking goes with them. A call waiting on me is shown whole
  # either way.
  class Transcript
    Unit = Data.define(:key, :lines, :final, :compact)

    SPINNER = %w[⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏]
    # Shown of a running script's output, and of a finished one's
    LIVE_LINES = 12
    OUTPUT_LINES = 200
    RESULT_LINES = 40

    attr_accessor :show_tools

    # The chat's project's uploads URL, for attachment:ID links (see Markdown)
    def attachments=(url)
      @markdown.attachments = url
    end

    def initialize(terminal, highlighter, show_tools: false)
      @t = terminal
      @highlighter = highlighter
      @markdown = Markdown.new(terminal, highlighter)
      @show_tools = show_tools
    end

    # Every unit of the chat, at the width; live is each running call's
    # output so far, by its id; tick turns the spinners
    def units(messages, chat, width:, live: {}, tick: 0)
      @width = width
      @live = live
      @tick = tick
      generating = chat && chat["status"] == "generating"
      units = messages.each_with_index.flat_map do |message, index|
        last = index == messages.size - 1
        case message["role"]
        when "user" then [user(message)]
        when "compaction" then [compaction(message)]
        else assistant(message, streaming: generating && last)
        end
      end
      # Nothing after a unit that may change is final yet, so the order holds
      settled = true
      units.map do |unit|
        settled &&= unit.final
        settled ? unit : unit.with(final: false)
      end
    end

    # The messages I've queued while the model works, after everything else
    # and never final, as mine are but dimmed, with how to take one back
    def queued(queued, width:)
      return [] if queued.empty?
      lines = queued.flat_map do |message|
        Ansi.word_wrap(message["content"].to_s, width - 2).each_with_index.map { |line, index| @t.paint((index.zero? ? "❯ " : "  ") + line, :gray) }
      end
      [*lines, @t.paint("  queued until the model's done · ↑ takes the last back", :gray, :italic)]
    end

    private

    def user(message)
      lines = Ansi.word_wrap(message["content"].to_s, @width - 2)
      Unit.new(key: "m#{message["id"]}", lines: lines.each_with_index.map { |line, index| (index.zero? ? @t.paint("❯ ", :bold, :magenta) : "  ") + @t.paint(line, :bold) },
        final: true, compact: false)
    end

    # Where the chat was compacted, as a rule across it: the model's given a
    # summary of what's above in place of it. The summary isn't shown. One
    # overbee did by itself says why, as the page does.
    def compaction(message)
      state = if message["compacting"] then "compacting…"
      elsif message["interrupted"] then "compaction stopped"
      else "compacted"
      end
      cause = compaction_cause(message) unless message["compacting"]
      by = " by #{message["model_name"]}" if message["model_name"]
      instructions = ": #{message["instructions"].split.join(" ")}" if message["instructions"]
      label = Terminal.truncate("── #{state}#{cause}#{"," if cause && by}#{by}#{instructions} ", @width)
      line = label + "─" * [@width - Terminal.width_of(label), 0].max
      Unit.new(key: "m#{message["id"]}", lines: [@t.paint(line, :gray)], final: !message["compacting"], compact: false)
    end

    def compaction_cause(message)
      at = ", at #{Lists.tokens(message["trigger_tokens"])}" if message["trigger_tokens"]
      case message["trigger"]
      when "before_message" then " before your message#{at}"
      when "mid_reply" then " mid-reply#{at}"
      when "overflow" then " when the context overflowed"
      end
    end

    def assistant(message, streaming:)
      id = message["id"]
      calls = message["tool_calls"]
      content = message["content"].to_s
      done = !streaming || calls.any?
      units = []
      if @show_tools && !message["thinking"].to_s.strip.empty?
        lines = Ansi.word_wrap(message["thinking"].strip, @width - 2).map { @t.paint("  #{it}", :gray, :italic) }
        units << Unit.new(key: "m#{id}t", lines: lines, final: done || !content.empty?, compact: false)
      end
      blocks = content.strip.empty? ? [] : @markdown.blocks(content, @width)
      blocks.each_with_index do |lines, index|
        units << Unit.new(key: "m#{id}b#{index}", lines: lines, final: done || index < blocks.size - 1, compact: false)
      end
      calls.each { units << tool_call(it) }
      units << Unit.new(key: "m#{id}i", lines: [@t.paint("(interrupted)", :gray)], final: true, compact: false) if message["interrupted"]
      units
    end

    def tool_call(call)
      final = %w[done stopped].include?(call["status"])
      asking = waiting?(call)
      if @show_tools || asking
        Unit.new(key: "c#{call["id"]}", lines: box(call), final: final, compact: false)
      else
        Unit.new(key: "c#{call["id"]}", lines: [one_line(call)], final: final, compact: true)
      end
    end

    def waiting?(call) = call["status"] == "waiting" && call["decision"].nil?

    def one_line(call)
      line = "#{@t.paint("▸ #{call["name"]}", :gray)}  #{@t.paint(summary(call), :gray)}  #{outcome(call)}"
      Terminal.truncate(line, @width)
    end

    # The tool's name and how it went, then what it did, in a frame
    def box(call)
      inner = @width - 2
      head = "╭─ #{call["name"]} ─ #{Terminal.strip(outcome(call))} "
      lines = [@t.paint(head + "─" * [@width - Terminal.width_of(head), 0].max, :gray)]
      body(call).each { |line| Ansi.hard_wrap(line, inner).each { lines << "#{@t.paint("│", :gray)} #{it}" } }
      lines << @t.paint("╰" + "─" * [@width - 1, 0].max, :gray)
    end

    def body(call)
      arguments = call["arguments"] || {}
      lines = case call["name"]
      when "execute_ruby" then script(call)
      when "edit_file" then [@t.paint(arguments["path"].to_s, :bold), *diff(edit_diff(call))]
      when "read_file" then [@t.paint(arguments["path"].to_s, :bold), *result(call, filename: arguments["path"])]
      else [*@highlighter.lines(JSON.pretty_generate(arguments), language: "json"), *result(call)]
      end
      lines += approval(call) if waiting?(call)
      lines += Ansi.word_wrap(@t.paint("Rejected: #{call["reason"]}", :yellow), @width - 2) if call["decision"] == "reject" && call["reason"]
      lines
    end

    def script(call)
      script = call["script"] || {}
      source = script["source_run"] || script["source"] || call.dig("arguments", "code")
      lines = @highlighter.lines(source, language: "ruby")
      if script["lint_diff"]
        lines += ["", @t.paint("The linter's corrections:", :gray), *diff(script["lint_diff"])]
      end
      lines += script["lint_errors"].to_a.map { @t.paint(it, :red) }
      if (live = @live[call["id"]])
        lines += ["", *output_lines(live, LIVE_LINES)]
      elsif script["stdout"].to_s != "" || script["stderr"].to_s != ""
        lines << ""
        lines += output_lines(script["stdout"], OUTPUT_LINES)
        lines += output_lines(script["stderr"], OUTPUT_LINES).map { @t.paint(Terminal.strip(it), :red) }
      elsif call["result"] && !script["status"]
        lines += ["", *output_lines(call["result"], RESULT_LINES)]
      end
      lines << @t.paint(script["note"], :gray) if script["note"]
      lines
    end

    def output_lines(text, limit)
      lines = text.to_s.chomp.split("\n", -1).map { Terminal.strip(it.delete("\r")) }
      return lines.map { @t.paint(it, :gray) } if lines.size <= limit
      [@t.paint("… #{lines.size - limit} lines before", :gray), *lines.last(limit).map { @t.paint(it, :gray) }]
    end

    def result(call, filename: nil)
      return [] unless call["result"]
      lines = call["result"].to_s.chomp.split("\n", -1)
      shown = lines.first(RESULT_LINES)
      shown = filename ? @highlighter.lines(shown.join("\n"), filename: filename) : shown.map { @t.paint(it, :gray) }
      shown += [@t.paint("… #{lines.size - RESULT_LINES} more lines", :gray)] if lines.size > RESULT_LINES
      ["", *shown]
    end

    # edit_file's diff: what it returns once written, or what I'm asked
    def edit_diff(call)
      result = call["result"].to_s
      return result if result.start_with?("---", "@@")
      call["question"].to_s[/```diff\n(.*?)```/m, 1].to_s
    end

    def diff(text) = @highlighter.lines(text.to_s, language: "diff")

    def approval(call)
      ["", *Ansi.word_wrap(@t.paint("Enter runs it. Esc rejects it, with what's typed as the reason.", :yellow, :bold), @width - 2)]
    end

    # As the web's collapsed block says: the script's first line, and so on
    def summary(call)
      arguments = call["arguments"] || {}
      text = case call["name"]
      when "execute_ruby" then arguments["code"].to_s.lines.map(&:strip).find { !it.empty? }
      when "read_file", "edit_file" then arguments["path"]
      when "search_history" then arguments["id"] || (arguments["chat"] && "chat #{arguments["chat"]}") || arguments["query"]
      when "search_scripts" then arguments["id"] ? "script #{arguments["id"]}" : arguments["query"]
      when "activate_skill" then arguments["name"]
      else arguments.values.first
      end
      text.to_s
    end

    def outcome(call)
      script = call["script"]
      case call["status"]
      when "pending" then @t.paint("queued", :gray)
      when "running" then @t.paint("#{SPINNER[@tick % SPINNER.size]} running", :cyan)
      when "waiting"
        if call["decision"].nil? then @t.paint("needs approval", :yellow, :bold)
        else @t.paint((call["decision"] == "run") ? "approved" : "rejected", :gray)
        end
      when "stopped" then @t.paint("stopped", :gray)
      else
        if script && call["name"] == "execute_ruby"
          script_outcome(script)
        elsif call["result"].to_s.start_with?("Error:")
          @t.paint("✗ error", :red)
        else
          @t.paint("✓", :green)
        end
      end
    end

    def script_outcome(script)
      duration = script["duration"] && ((script["duration"] < 10) ? "#{script["duration"].round(2)}s" : "#{script["duration"].round}s")
      case script["status"]
      when "ran" then script["exit_status"].to_i.zero? ? @t.paint("✓ #{duration}", :green) : @t.paint("✗ exit #{script["exit_status"]} #{duration}", :red)
      when "timed_out" then @t.paint("✗ timed out", :red)
      when "rejected" then @t.paint("✗ syntax error", :red)
      when "declined" then @t.paint("declined", :gray)
      when "stopped" then @t.paint("stopped", :gray)
      else @t.paint("✗ #{script["status"]}", :red)
      end
    end
  end
end
