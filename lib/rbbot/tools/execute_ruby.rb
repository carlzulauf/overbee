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
        The script is checked with standard (Ruby's linter) first, and its style is
        autocorrected: you get back the corrected code, which is what ran, so write in
        that style next time. Anything the linter can't fix is an error, and the script
        doesn't run. Advice about method length and complexity comes back with the
        output but doesn't stop a script. Scripts run with a timeout of a couple of
        minutes, and long output is cut down to its start and end.
      TEXT
      parameters properties: {code: {type: "string", description: "The Ruby script"}}, required: %w[code]

      # With a line for each thing rbbot's extensions add to scripts
      def description(_context = nil)
        docs = Extensions.docs
        return super if docs.empty?
        "#{super}\n\nThese are loaded before every script, without a require:\n#{docs.map { |doc| "- #{doc}" }.join("\n")}"
      end

      def call(arguments, context)
        report(context.run_ruby(arguments["code"], tool: name))
      end

      def report(script)
        lint = script.lint_result
        return rejected(lint) if script.status == "rejected"
        return "The script wasn't run: #{(script.note || "declined").chomp(".")}." if script.status == "declined"
        [ran(script), corrected(lint), advice(lint), output(script)].compact.join("\n\n")
      end

      private

      def rejected(lint)
        <<~TEXT.strip
          The script wasn't run. The linter found problems it couldn't fix:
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

      def corrected(lint)
        return unless lint&.changed?
        "The linter corrected the script. This is what ran:\n```ruby\n#{lint.corrected.chomp}\n```"
      end

      def advice(lint)
        return if lint.nil? || lint.advice.empty?
        "Advice (it didn't stop the script):\n#{lint.advice.map { |offense| "- #{offense}" }.join("\n")}"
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
