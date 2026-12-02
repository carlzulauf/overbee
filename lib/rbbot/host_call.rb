module Rbbot
  # One of overbee's own scripts, run on a host for the result it prints: a
  # tool's read, the environment probe, a gem install. The script's not the
  # only thing that can print there, as a project's dev shell may greet the
  # terminal it thinks it has (a shellHook's echo), so the script prints its
  # result between two lines with a token made for this run, which a file it
  # reads can't hold, and the result is what's between them, on as many
  # lines as it takes. What's printed outside them is left out.
  #
  #   call = HostCall.new(SCRIPT, path: "app.rb")
  #   script = context.run_ruby(call.source, ...)
  #   call.result(script.stdout) # => the value the script gave rbbot_result
  class HostCall
    # The script printed no result, or one that isn't JSON
    class Error < StandardError; end

    # Ruby ahead of the script: its data, and the methods that print its
    # result. Each run's token is in the data, so the script stays the same.
    HELPERS = <<~'RUBY'
      require "json"

      # What overbee sent, after __END__
      RBBOT_DATA = JSON.parse(DATA.read)

      # Prints text as the script's result, between this run's markers
      def rbbot_output(text)
        token = RBBOT_DATA.fetch("rbbot_token")
        $stdout.write("\n#{token} start\n", text, "\n#{token} end\n")
        $stdout.flush
      end

      # Prints a value, as JSON, as the script's result
      def rbbot_result(value) = rbbot_output(JSON.generate(value))
    RUBY

    attr_reader :source, :token

    def initialize(script, data = {})
      @token = "rbbot-result-#{SecureRandom.hex(16)}"
      @source = Rbbot.with_data(HELPERS + script, data.merge(rbbot_token: @token))
    end

    # The text the script printed with rbbot_output, or nil when there's
    # none, as when it failed first, or its output was cut short
    def output(stdout)
      stdout = stdout.to_s
      start = "\n#{token} start\n"
      from = stdout.index(start) or return
      from += start.length
      to = stdout.index("\n#{token} end\n", from) or return
      stdout[from...to]
    end

    # The text the script printed with rbbot_output. Raises Error when
    # there isn't any, saying what was printed instead.
    def output!(stdout)
      output(stdout) or raise Error, "the host's script printed no result#{printed(stdout)}"
    end

    # The value the script printed with rbbot_result. Raises Error when
    # there isn't one, or it isn't JSON.
    def result(stdout)
      JSON.parse(output!(stdout))
    rescue JSON::ParserError => e
      raise Error, "the host's script printed a result that isn't JSON (#{e.message.truncate(200)})"
    end

    private

    def printed(stdout)
      stdout = stdout.to_s.strip
      stdout.empty? ? "" : ", only: #{stdout.truncate(300)}"
    end
  end
end
