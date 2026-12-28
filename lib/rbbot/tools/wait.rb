module Rbbot
  module Tools
    # Waits for time to pass, or for something to finish, without a script:
    # the model ends its turn, and overbee wakes the chat with a message
    # once the wait's over (see ChatWait), with the note the model left
    # itself. Models used to sleep in scripts instead, several in a row, up
    # to the timeout, to wait for CI, deploys and builds.
    #
    # A condition, until, is Ruby the model wrote, so it's linted and
    # approved as a script is, and then run once, as part of the call, and
    # recorded as a Script (later checks aren't, at one a minute), so a
    # mistake in it, or a condition that's already true, comes back now
    # rather than in a week. Nothing's saved before that: RubyLLM runs a call
    # that waited on my approval again from the top.
    class Wait < Tool
      parameters properties: {
        minutes: {type: "number", description: "How long to wait at most, in minutes, up to #{ChatWait::LONGEST.in_minutes.to_i} (a week)"},
        note: {type: "string", description: "A note to yourself for when you wake: what you were waiting for, and what to do next. It's given back to you then."},
        until: {type: "string", description: <<~TEXT.squish},
          Optional: Ruby whose last value is truthy once what you're waiting for is done, which wakes you early, such as
          `!%x(gh pr checks 13).include?("pending")`. It's run first now, then every `every` seconds, on the host,
          in the project's directory, as plain Ruby of its own: not in this chat's Ruby process, so none of its variables
          are there, and without the helpers and gems its scripts have, so `require` what it needs from Ruby's standard
          library. Its output is given to you when you wake.
        TEXT
        every: {type: "integer", description: "Seconds between checks of `until`, from #{ChatWait::EVERY.min} to #{ChatWait::EVERY.max}, #{ChatWait::DEFAULT_EVERY} by default"},
        cancel: {type: "boolean", description: "Cancel the chat's wait instead, as the rest is no longer needed"}
      }

      def description(context = nil)
        <<~TEXT.squish
          Waits, without a script, for time to pass or something to finish, then wakes you with a message in this chat,
          carrying your note, to carry on. Use it whenever you'd wait longer than a minute or so, for CI, a review, a
          deploy, a build or a process in the background, rather than sleeping or polling in a
          #{tool(:execute_ruby, context)} script, which times out and keeps the chat busy. Once it's set, end your turn
          straight away, saying briefly what you're waiting for. You're woken when the time's up, or as soon as `until`
          is true. I can message you meanwhile, which doesn't end the wait. A chat has one wait: setting another
          replaces it.
        TEXT
      end

      def available?(context) = context.chat.present?

      def call(arguments, context)
        return cancel(context.chat) if arguments["cancel"] == true || arguments["cancel"] == "true"
        minutes, error = minutes(arguments["minutes"])
        return error if error
        note = arguments["note"].to_s.strip
        return "Error: give a note, saying what you're waiting for and what to do next, for when you wake." if note.empty?
        condition = arguments["until"].to_s.strip.presence
        every = arguments["every"].presence&.to_i&.clamp(ChatWait::EVERY) || ChatWait::DEFAULT_EVERY

        if condition
          refused = check_first(condition, minutes, every, context)
          return refused if refused
        end
        wait = ChatWait.start!(chat: context.chat, note:, minutes:, condition:, every:, tool_call_id: context.tool_call_id)
        started(wait)
      end

      private

      def minutes(value)
        minutes = Float(value.to_s, exception: false)
        return [nil, "Error: give minutes, how long to wait at most."] if minutes.nil?
        longest = ChatWait::LONGEST.in_minutes.to_i
        return [nil, "Error: minutes must be more than 0, and at most #{longest} (a week)."] unless minutes.positive? && minutes <= longest
        [minutes, nil]
      end

      # Lints the condition, asks for approval, and checks it once. Returns
      # what to tell the model when the wait's not to be set, or nil.
      def check_first(condition, minutes, every, context)
        lint = Lint.check(condition, mode: context.lint_mode)
        return "The wait wasn't set, because `until` has errors:\n#{lint.errors.map { "- #{it}" }.join("\n")}" unless lint.ok?
        summary = "Wait up to #{duration(minutes)}, checking this every #{every}s, and wake the model once it's true"
        decision = context.request_approval(:wait, summary:, source: condition)
        return "The wait wasn't set: #{(decision.reason || "I declined it").chomp(".")}." unless decision.approved?

        script = context.run_ruby(ChatWait.check_source(condition), tool: name, lint: false, approve: false, extensions: false)
        return "The wait wasn't set: #{(script.note || "stopped").chomp(".")}." if script.status == "declined"
        check = ChatWait::Check.from(script)
        output = "\n\nIts output:\n```\n#{check.output}\n```" if check.output.present?
        if check.met
          "`until` is already true, so the wait wasn't set: carry on now.#{output}"
        elsif check.error
          "Error: checking `until` failed (#{check.error}), so the wait wasn't set. Fix it and try again.#{output}"
        end
      end

      def started(wait)
        checking = " or sooner, once `until` is true (checked every #{wait.check_every}s)" if wait.condition
        <<~TEXT.squish
          Waiting until #{wait.clock(wait.wake_at)}, #{duration((wait.wake_at - wait.created_at) / 60)} from now#{checking}.
          End your turn now, saying briefly what you're waiting for. When it's over, a message from overbee wakes you, with your note.
        TEXT
      end

      def cancel(chat)
        wait = chat.pending_wait or return "There's no wait to cancel."
        wait.cancel!
        "The wait you set at #{wait.clock(wait.created_at)} is cancelled, so it won't wake you."
      end

      def duration(minutes)
        minutes = minutes.round
        return "#{minutes} #{"minute".pluralize(minutes)}" if minutes < 120
        hours = (minutes / 60.0).round(1)
        "#{(hours % 1).zero? ? hours.to_i : hours} hours"
      end
    end
  end
end
