module Rbbot
  # What a tool call works in: the chat's host and directory, the model, and
  # how scripts are approved. Everything a tool does on a host goes through
  # #run_ruby, so it's linted (if it's the model's), approved, run, and
  # recorded as a Script, like the model's own scripts.
  #
  # The chat builds one per reply, say, with its own approver (see
  # Rbbot::Approval), and auto, which says, at each call, whether the chat's
  # on auto-run, so turning it on or off counts from the next call. #stop,
  # from another thread, stops the scripts that are running and refuses any
  # more.
  #
  # Tool calls can run at once, each on a thread of its own, as Claude
  # Code's do over MCP, and RubyLLM's with concurrency. So the call a thread
  # is running (#tool_call_id) is that thread's, and so is an approver set
  # for it (#with_approver), and every script running is stopped.
  #
  # images says the model can be shown images, as a Claude chat's can,
  # through MCP, so read_file gives an image file as an Rbbot::Image.
  #
  # claude says the model's reached through Claude Code, which names rbbot's
  # tools as MCP's (mcp__rbbot__read_file), so the prompt names them so too
  # (#tool), and a prompt can say what's only for it (see Rbbot::Prompt).
  class Context
    # What's asked about even on auto-run, which is for scripts and edits on
    # my own machines: a connector's call reaches someone else's service
    ASKED_ON_AUTO = %i[connector]

    attr_reader :host, :directory, :chat, :model, :timeout, :auto
    # How the model's scripts are linted: one of LintMode::ALL
    attr_reader :lint_mode
    attr_accessor :on_output
    # Given a tool call's result, says whether the model's turn is to end
    # once the round's calls are done, as the chat's due to be compacted
    # (see ChatReply#compaction_check?), or nil to never end it
    attr_accessor :compaction_check
    attr_writer :approver
    attr_writer :images
    attr_writer :claude

    def images? = !!@images
    def claude? = !!@claude

    # A tool's name as the model's given it, to name it by in a prompt
    def tool(name) = Tools.named(name, claude: claude?, context: self)

    def initialize(host:, directory:, chat: nil, model: nil, approver: Approval::AUTO, auto: nil, timeout: Runner::TIMEOUT, on_output: nil,
      lint_mode: LintMode::DEFAULT)
      @host = host
      @lint_mode = lint_mode
      @directory = directory
      @chat = chat
      @model = model
      @approver = approver
      @auto = auto
      @timeout = timeout
      @on_output = on_output
      @lock = Mutex.new
      @activated_skills = Set.new
      @runs = Set.new
      @tool_call_ids = Concurrent::Map.new
      @approvers = Concurrent::Map.new
    end

    # The tool call this thread is running
    def tool_call_id = @tool_call_ids[Thread.current]

    def tool_call_id=(id)
      id ? @tool_call_ids[Thread.current] = id : @tool_call_ids.delete(Thread.current)
    end

    # Forgets the call, on whichever thread ran it, as RubyLLM may end it
    # on another
    def end_call(id)
      @tool_call_ids.each_pair { |thread, call_id| @tool_call_ids.delete(thread) if call_id == id }
    end

    # The approver for this thread's call: the context's own, unless one's
    # set for the call (#with_approver)
    def approver = @approvers[Thread.current] || @approver

    def with_approver(approver)
      @approvers[Thread.current] = approver
      yield
    ensure
      @approvers.delete(Thread.current)
    end

    # Lints (unless lint: false), asks for approval (unless approve: false),
    # runs and records source, returning the saved Script. A syntax error
    # rejects a script, and so do the linter's offenses when lint_mode is
    # blocking; otherwise they're recorded as warnings (or, disabled, not
    # looked for), and it runs as written. A rejected or declined script is
    # recorded too, without running. rbbot's extensions
    # (see Rbbot::Extensions) are loaded before it when extensions is true,
    # as they are for the model's scripts, the ones that are linted.
    #
    # record_stdout, given the output, returns what's kept of it in the
    # record, for a tool whose output is data that would only bloat the
    # record and its search index, as an image's base64 would. The script
    # that's returned has it all in #full_stdout.
    def run_ruby(source, tool: "execute_ruby", lint: true, approve: true, extensions: lint, record_stdout: nil)
      script = Script.new(tool:, source:, source_run: source, host_name: host.name, directory:, model:,
        chat_id: chat&.id, tool_call_id:)
      return refuse(script, "declined", "Stopped") if stopped?

      if lint
        result = Lint.check(source, mode: lint_mode)
        script.lint = result.to_h
        return refuse(script, "rejected") unless result.ok?
      end

      if approve
        decision = request_approval(:script, source: script.source_run, original: source)
        return refuse(script, "declined", decision.reason) unless decision.approved?
      end

      run(script, prelude: (Extensions.prelude if extensions), record_stdout:)
    end

    # Copies the file at path on the host (relative to the directory) into
    # to, an IO, refusing one over limit bytes. See #transfer.
    def copy_from_host(path, to:, limit:, tool:, summary:)
      transfer(Transfer.download_source(path, limit:), tool:, summary:) do |copy, progress|
        copy.download(path, to:, limit:, &progress)
      end
    end

    # Copies size bytes from from, an IO, to the file at path on the host.
    # See #transfer.
    def copy_to_host(path, from:, size:, tool:, summary:)
      transfer(Transfer.upload_source(path, size:), tool:, summary:) do |copy, progress|
        copy.upload(path, from:, size:, &progress)
      end
    end

    # What a tool tells the model of a copy (see #transfer) that wasn't made
    def self.failure(script)
      case script.status
      when "declined" then "The copy wasn't made: #{(script.note || "declined").chomp(".")}."
      when "timed_out" then "Error: the copy timed out after #{script.duration.to_f.round}s, and was stopped."
      when "stopped" then "Error: #{(script.note || "the copy was stopped").chomp(".")}."
      else "Error: #{script.stderr.presence&.strip || "the copy failed"}"
      end
    end

    # Asks the approver, unless the chat has been stopped, or is on auto-run
    # right now, which approves, but for the kinds ASKED_ON_AUTO
    def request_approval(kind, payload)
      return Approval.reject("Stopped") if stopped?
      return Approval.approve if !ASKED_ON_AUTO.include?(kind) && auto&.call
      approver.call(kind, payload, self)
    end

    # The tools of the chat's connectors that aren't off (see
    # Rbbot::ConnectorTool), built once, from what the connectors last
    # listed, so they're the same throughout a reply
    def connector_tools
      @connector_tools ||= chat.respond_to?(:connectors) ? ConnectorTool.for(chat.connectors.to_a) : []
    end

    # The reply's connection to a connector's server, made on first use, and
    # kept until #close_connectors
    def connector_client(connector)
      @lock.synchronize do
        raise ConnectorClient::Error, "Stopped" if stopped?
        (@connector_clients ||= {})[connector.id] ||= ConnectorClient.new(connector)
      end
    end

    # Closes the reply's connections, once it's over
    def close_connectors
      clients = @lock.synchronize { (@connector_clients || {}).values.tap { @connector_clients = {} } }
      clients.each(&:close)
    end

    def stop
      @lock.synchronize do
        @stopped = true
        @runs.each(&:stop)
        (@connector_clients || {}).each_value(&:cancel)
      end
    end

    def stopped? = !!@stopped

    # The host's environment, probed once (see Rbbot::Probe). A chat keeps
    # it, and hands it to the next context.
    def environment
      @environment ||= Probe.run(self)
    end

    attr_writer :environment

    def skills
      @skills ||= SkillCatalog.new(environment.fetch("skills", {}), disabled: ContextToggle.disabled(:skill))
    end

    # Skill names activated in this context, which activate_skill doesn't
    # load twice. A chat that outlives its context passes them on.
    attr_reader :activated_skills

    # Whether the model's scripts run in the chat's resident Ruby process
    # (see Rbbot::Resident), so what one defines is there for the next,
    # rather than each in a ruby of its own. Only a chat has one.
    def resident? = chat.present? && resident_scripts?

    # Whether the model's told its scripts run in a resident process, which
    # a context with no chat yet, as a new chat's system prompt is shown in,
    # is too
    def resident_scripts? = @resident != false

    attr_writer :resident

    # A file's bytes, copied by an Rbbot::Transfer, which the block starts,
    # once approved (as a :transfer, with the summary, a sentence saying
    # what's copied where, and the source). It's recorded as a Script whose
    # source is the Ruby that ran on the host, and whose output says how
    # much was copied, never the bytes themselves. Progress goes to
    # on_output as it would a script's, and #stop ends it.
    def transfer(source, tool:, summary:)
      script = Script.new(tool:, source:, source_run: source, host_name: host.name, directory:, model:,
        chat_id: chat&.id, tool_call_id:)
      return refuse(script, "declined", "Stopped") if stopped?
      decision = request_approval(:transfer, summary:, source:)
      return refuse(script, "declined", decision.reason) unless decision.approved?

      script.update!(status: "running")
      copy = Transfer.new(host, directory, timeout:)
      @lock.synchronize do
        @runs << copy
        copy.stop if stopped?
      end
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      output = output_for(tool_call_id)
      result = yield copy, ->(bytes) { output&.call(:stdout, "#{bytes.to_fs(:human_size)} copied\n") }
      @lock.synchronize { @runs.delete(copy) }
      status = {too_big: "stopped", timed_out: "timed_out", stopped: "stopped", failed: "failed"}.fetch(result.status, "ran")
      note = "It was over the limit, so the copy was stopped" if result.status == :too_big
      script.update!(status:, note:, exit_status: result.exit_status, stderr: result.stderr,
        stdout: "#{summary}: #{result.bytes.to_fs(:human_size)} copied\n#{result.output}",
        duration: Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
      script
    end

    private

    # Recorded as running first, so the chat can show it while it runs.
    # The model's scripts run in the chat's resident process, when it has
    # one; everything else as a one-off.
    def run(script, prelude: nil, record_stdout: nil)
      script.update!(status: "running")
      resident = script.tool == "execute_ruby" && resident?
      output = output_for(tool_call_id)
      run = resident ? start_resident(script, &output) : Runner.new(host, directory, timeout:).start(script.source_run, prelude:, &output)
      @lock.synchronize do
        @runs << run
        run.stop if stopped?
      end
      result = run.wait
      @lock.synchronize { @runs.delete(run) }
      script.assign_attributes(status: result.status.to_s, stdout: record_stdout ? record_stdout.call(result.stdout) : result.stdout,
        stderr: result.stderr, exit_status: result.exit_status, duration: result.duration,
        note: ("Output was cut short at #{Runner::KEEP.to_fs(:human_size)} a stream" if result.truncated))
      record_resident(script, result) if resident
      script.save!
      script.full_stdout = result.stdout
      script
    end

    def start_resident(script, &)
      Resident.start(host, directory, script.source_run, name: Resident.name_for(chat:), chat:, timeout:,
        run: {id: script.id, tool_call_id:, chat: chat.id, model:}, &)
    end

    # The output callback, told which call the output's for when it takes
    # that too, as several can run at once
    def output_for(call_id)
      return unless on_output
      return on_output if on_output.arity == 2
      ->(stream, text) { on_output.call(stream, text, call_id) }
    end

    # The value, what the script defined, and the process it ran in, with a
    # note when the script started the process, or the process had to end
    def record_resident(script, result)
      process = RubyProcess.track!(host:, name: Resident.name_for(chat:), info: result.process, chat:)
      notes = [script.note]
      notes << process.fresh_note if result.started && process
      notes << "The script's threads wouldn't stop, so its Ruby process was ended, and everything scripts had defined with it. The next script starts a fresh one." if result.abandoned
      script.assign_attributes(value: result.value, definitions: result.definitions, ruby_process: process,
        note: notes.compact.join("\n").presence)
    end

    def refuse(script, status, note = nil)
      script.update!(status:, note:)
      script
    end
  end
end
