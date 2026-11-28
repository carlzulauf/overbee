module Rbbot
  # What a tool call works in: the chat's host and directory, the model, and
  # how scripts are approved. Everything a tool does on a host goes through
  # #run_ruby, so it's linted (if it's the model's), approved, run, and
  # recorded as a Script, like the model's own scripts.
  #
  # The chat builds one per reply, say, with its own approver (see
  # Rbbot::Approval), and auto, which says, at each call, whether the chat's
  # on auto-run, so turning it on or off counts from the next call. #stop,
  # from another thread, stops the script that's running and refuses any
  # more.
  #
  # images says the model can be shown images, as a Claude chat's can,
  # through MCP, so read_file gives an image file as an Rbbot::Image.
  class Context
    attr_reader :host, :directory, :chat, :model, :timeout, :auto
    attr_accessor :approver, :tool_call_id, :on_output
    attr_writer :images

    def images? = !!@images

    def initialize(host:, directory:, chat: nil, model: nil, approver: Approval::AUTO, auto: nil, timeout: Runner::TIMEOUT, on_output: nil)
      @host = host
      @directory = directory
      @chat = chat
      @model = model
      @approver = approver
      @auto = auto
      @timeout = timeout
      @on_output = on_output
      @lock = Mutex.new
      @activated_skills = Set.new
    end

    # Lints (unless lint: false), asks for approval (unless approve: false),
    # runs and records source, returning the saved Script. Only a syntax
    # error rejects a script; the linter's other findings are recorded as
    # warnings, and it runs as written. A rejected or declined script is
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
        result = Lint.check(source)
        script.lint = result.to_h
        return refuse(script, "rejected") unless result.ok?
      end

      if approve
        decision = request_approval(:script, source: script.source_run, original: source)
        return refuse(script, "declined", decision.reason) unless decision.approved?
      end

      run(script, prelude: (Extensions.prelude if extensions), record_stdout:)
    end

    # Asks the approver, unless the chat has been stopped, or is on auto-run
    # right now, which approves
    def request_approval(kind, payload)
      return Approval.reject("Stopped") if stopped?
      return Approval.approve if auto&.call
      approver.call(kind, payload, self)
    end

    def stop
      @lock.synchronize do
        @stopped = true
        @run&.stop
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
      @skills ||= SkillCatalog.new(environment.fetch("skills", {}))
    end

    # Skill names activated in this context, which activate_skill doesn't
    # load twice. A chat that outlives its context passes them on.
    attr_reader :activated_skills

    private

    # Recorded as running first, so the chat can show it while it runs
    def run(script, prelude: nil, record_stdout: nil)
      script.update!(status: "running")
      run = Runner.new(host, directory, timeout:).start(script.source_run, prelude:, &on_output)
      @lock.synchronize do
        @run = run
        run.stop if stopped?
      end
      result = run.wait
      @lock.synchronize { @run = nil }
      script.update!(status: result.status.to_s, stdout: record_stdout ? record_stdout.call(result.stdout) : result.stdout,
        stderr: result.stderr, exit_status: result.exit_status, duration: result.duration,
        note: ("Output was cut short at #{Runner::KEEP.to_fs(:human_size)} a stream" if result.truncated))
      script.full_stdout = result.stdout
      script
    end

    def refuse(script, status, note = nil)
      script.update!(status:, note:)
      script
    end
  end
end
