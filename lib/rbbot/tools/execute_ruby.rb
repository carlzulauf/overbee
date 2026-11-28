module Rbbot
  module Tools
    # The main tool: a script, linted and run on the chat's host
    class ExecuteRuby < Tool
      description <<~TEXT.squish
        Runs a Ruby script on the host, in the project's directory, and returns its
        output. This is how you do things: read and search files, run commands, check
        and change the system. Write simple imperative scripts, top to bottom. Once a
        script gets long, break it into methods, and use classes or structs where they
        fit. Readability over brevity: someone reads every script, often before it runs.
        Run commands with `system` or `Open3` (capture2e, capture3) and an argv array,
        such as `system("git", "status")`, never a shell string or backticks. When a
        skill's instructions say to run a shell command or a script, do it that way.
        The script runs exactly as written. Only a syntax error stops it. It's also
        checked with standard (Ruby's linter), and what that finds comes back as
        warnings with the output, so write in that style next time. Each kind of
        warning is mentioned once in a chat, so you're not told about the same thing
        twice. Scripts run with a timeout of about 11 minutes, and long output is cut
        down to its start and end.
      TEXT
      parameters properties: {code: {type: "string", description: "The Ruby script"}}, required: %w[code]
      concurrent!

      # What the model needs to know of a chat's Ruby process (see
      # Rbbot::Resident), where its scripts run
      PERSISTENT = <<~TEXT
        Scripts run in this chat's own Ruby process, which stays: the locals, instance variables, globals, methods, classes and gems a script defines or loads are there for the scripts after it, so load data once and use it again. A script's last value comes back as `=> …`, so it can end with an expression rather than printing it, and what it defined is listed. When a script says it started a fresh process, what earlier scripts defined is gone.
        Scripts can run at the same time, each in a thread of the same process, all changing the same state:
        - A local is seen only by scripts that start after it's assigned, and not inside `def`. For data scripts running at once share, use @ivars, $globals or `Execute.shared` (a thread-safe Hash).
        - Read-modify-write (`count += 1`) isn't atomic: use `Execute.lock(:name) { … }`, and `Execute.once(:key) { … }` to load something once however many scripts ask.
        - `Dir.chdir`, `fork`, `exec` and `Signal.trap` are refused: pass `chdir:` to `system` or `Open3` instead. Changing ENV changes it for every script. `exit` ends just the script; `exit!` ends the process, and everything in it.
        - Leave Pry's locals alone (`_`, `_in_`, `_out_`, `_ex_`, `pry_instance`): I may attach a REPL to the process.
        `Execute.init_rails` boots the project's Rails app in the process, once, so its models are there for every script after. `Execute.forget(:name)` lets a big local or @ivar go. `Execute.help` lists the rest.
      TEXT

      # With what a chat's process keeps, and a line for each thing rbbot's
      # extensions add to scripts
      def description(context = nil)
        text = super
        text += "\n\n#{PERSISTENT.chomp}" if context.nil? || context.resident_scripts?
        docs = Extensions.docs
        return text if docs.empty?
        "#{text}\n\nThese are loaded before every script, without a require:\n#{docs.map { |doc| "- #{doc}" }.join("\n")}"
      end

      def call(arguments, context)
        report(context.run_ruby(arguments["code"], tool: name))
      end

      def report(script)
        lint = script.lint_result
        return rejected(lint) if script.status == "rejected"
        return "The script wasn't run: #{(script.note || "declined").chomp(".")}." if script.status == "declined"
        [ran(script), script.note.presence, warnings(script, lint), output(script), value(script), definitions(script)].compact.join("\n\n")
      end

      KINDS = {"locals" => "locals", "ivars" => "instance variables", "globals" => "globals",
               "constants" => "constants", "methods" => "methods"}

      private

      # The script's last value, from its resident process, as `=> …`
      def value(script)
        "=> #{script.value}" if script.value.present?
      end

      # What the script defined, which later scripts in the chat can use
      def definitions(script)
        kinds = script.definitions.to_h.filter_map do |kind, names|
          "#{KINDS.fetch(kind, kind)} #{names.first(20).map { |name| "`#{name}`" }.join(", ")}#{" and #{names.size - 20} more" if names.size > 20}" if names.present?
        end
        "Defined: #{kinds.join("; ")}." if kinds.any?
      end

      def rejected(lint)
        <<~TEXT.strip
          The script wasn't run, because of syntax errors:
          #{lint.errors.map { |error| "- #{error}" }.join("\n")}
        TEXT
      end

      def ran(script)
        took = "#{script.duration.to_f.round(2)}s"
        case script.status
        when "ran" then "Exit status #{script.exit_status}, in #{took}."
        when "timed_out" then "Timed out after #{took}, and was killed."
        when "stopped" then "Stopped after #{took}."
        else "Couldn't be run."
        end
      end

      # The linter's findings, a line for each cop not already mentioned in
      # the chat, with the other lines it found the same thing on
      def warnings(script, lint)
        return if lint.nil?
        seen = reported_cops(script)
        fresh = lint.warnings.reject { |offense| seen.include?(offense.cop) }.group_by(&:cop)
        return if fresh.empty?
        lines = fresh.values.map do |offenses|
          also = offenses.drop(1).map(&:line).uniq
          "- #{offenses.first}#{" (also line#{"s" if also.size > 1} #{also.join(", ")})" if also.any?}"
        end
        "Lint warnings (the script still ran; each is mentioned once in a chat):\n#{lines.join("\n")}"
      end

      # Cops the chat's earlier scripts were warned about
      def reported_cops(script)
        return Set.new unless script.chat_id
        earlier = Script.where(chat_id: script.chat_id, tool: name).where(id: ...script.id).where.not(lint: nil)
        earlier.filter_map(&:lint_result).flat_map { |lint| lint.warnings.map(&:cop) }.to_set
      end

      def output(script)
        streams = {"stdout" => script.stdout, "stderr" => script.stderr}.compact_blank
        return "There was no output." if streams.empty?
        limit = Rbbot::OUTPUT_LIMIT / streams.size
        streams.map { |name, text| "#{name}:\n```\n#{Rbbot.truncate(text, limit).chomp}\n```" }.join("\n\n")
      end
    end
  end
end
