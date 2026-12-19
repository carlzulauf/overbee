require "prism"
# Loaded here rather than by Bundler: in development, with the first script
require "standard"

module Rbbot
  # Checks a model's script before it runs: Prism for its syntax, which
  # rejects the script, then standard, as the mode (see LintMode) says:
  #
  # - informational: offenses are warnings for the model to learn from,
  #   and the script runs
  # - blocking: offenses reject the script, for the model to send again
  # - disabled: standard isn't run, only Prism
  #
  # Nothing is autocorrected: the script runs as written. Metrics cops,
  # which standard turns off, come back as advice, which never rejects one.
  #
  # Records from before linting was informational have autocorrections
  # (corrected, #diff) and offenses that rejected their script, and are
  # read back as they were.
  #
  # RuboCop runs in process, with its config built once, so a script takes
  # milliseconds rather than RuboCop's boot time.
  module Lint
    Offense = Data.define(:cop, :line, :column, :message) do
      def self.from_h(hash) = new(**hash.symbolize_keys.slice(*members))
      def to_s = "line #{line}: #{cop}: #{message}"
    end

    # A record from before modes is informational
    Result = Data.define(:source, :corrected, :syntax_errors, :offenses, :advice, :duration, :mode) do
      def self.from_h(hash)
        hash = hash.symbolize_keys
        offenses = ->(list) { Array(list).map { |offense| Offense.from_h(offense) } }
        new(source: hash[:source], corrected: hash[:corrected], syntax_errors: offenses[hash[:syntax_errors]],
          offenses: offenses[hash[:offenses]], advice: offenses[hash[:advice]], duration: hash[:duration],
          mode: hash[:mode] || LintMode::INFORMATIONAL)
      end

      def ok? = syntax_errors.empty? && !blocked?
      def blocking? = mode == LintMode::BLOCKING
      # Whether the linter's offenses, rather than the syntax, rejected it
      def blocked? = blocking? && offenses.any?
      def changed? = corrected != source
      def diff = changed? ? Diff.unified(source, corrected, "script.rb") : ""

      # What the model is told when its script is rejected: its syntax
      # errors, or else, when linting blocks, the offenses
      def errors
        return syntax_errors.map { |error| "line #{error.line}, column #{error.column}: #{error.message}" } if syntax_errors.any?
        blocking? ? offenses.map(&:to_s) : []
      end

      # What's found that doesn't stop a script: advice, and the offenses
      # too unless linting blocks
      def warnings = blocking? ? advice : offenses + advice

      def to_h = super.merge(syntax_errors: syntax_errors.map(&:to_h), offenses: offenses.map(&:to_h), advice: advice.map(&:to_h))
    end

    # Off in standard, so they're turned on here, as advice only
    ADVICE = %w[
      Metrics/AbcSize Metrics/BlockNesting Metrics/ClassLength Metrics/CyclomaticComplexity
      Metrics/MethodLength Metrics/ModuleLength Metrics/ParameterLists Metrics/PerceivedComplexity
    ]
    # On in standard, but they'd flag what scripts are meant to do: leave
    # values in variables, globals included, for later scripts, and end with
    # a value to show
    OFF = %w[Lint/UselessAssignment Style/GlobalVars Lint/Void]
    # RuboCop needs a path for the script, though nothing is read from it
    PATH = "/rbbot/script.rb"

    # Collects the offenses RuboCop finds, rather than printing them
    class Collector < RuboCop::Formatter::BaseFormatter
      attr_reader :offenses

      def file_finished(_file, offenses)
        @offenses = offenses
      end
    end

    LOCK = Mutex.new

    def self.check(source, mode: LintMode::DEFAULT)
      raise ArgumentError, "unknown lint mode #{mode.inspect}" unless LintMode.valid?(mode)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      # Models seldom end a script with a newline, which isn't worth telling
      # them about every time
      source = source.to_s.end_with?("\n") ? source.to_s : "#{source}\n"
      syntax_errors = Prism.parse(source).errors.map do |error|
        Offense.new(cop: "Syntax", line: error.location.start_line, column: error.location.start_column + 1, message: error.message)
      end
      linted = syntax_errors.empty? && mode != LintMode::DISABLED
      corrected, offenses, advice = linted ? standard(source) : [source, [], []]
      Result.new(source:, corrected:, syntax_errors:, offenses:, advice:, mode:,
        duration: Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
    end

    # RuboCop's runner and config aren't safe to share between threads
    def self.standard(source)
      LOCK.synchronize do
        options = {stdin: source.dup, cache: "false", formatters: []}
        runner = RuboCop::Runner.new(options, config_store)
        collector = collector_for(runner)
        runner.run([PATH])
        found = Array(collector.offenses).map do |offense|
          Offense.new(cop: offense.cop_name, line: offense.line, column: offense.column + 1, message: offense.message.delete_prefix("#{offense.cop_name}: "))
        end
        advice, offenses = found.partition { |offense| ADVICE.include?(offense.cop) }
        [source, offenses, advice]
      end
    end

    # The runner makes its formatters from options, which only take a class
    # name, so it's handed the collector directly
    def self.collector_for(runner)
      collector = Collector.new(File::NULL, {})
      set = RuboCop::Formatter::FormatterSet.new
      set << collector
      runner.define_singleton_method(:formatter_set) { set }
      collector
    end

    def self.config_store
      @config_store ||= begin
        store = Standard::BuildsConfig.new.call([], Rails.root.to_s).rubocop_config_store
        config = store.instance_variable_get(:@options_config)
        ADVICE.each { |cop| config[cop] = config[cop].to_h.merge("Enabled" => true) }
        OFF.each { |cop| config[cop] = config[cop].to_h.merge("Enabled" => false) }
        store
      end
    end

    # Loads standard and builds its config ahead of the first script, which
    # otherwise waits on both
    def self.warm
      config_store
      self
    end
  end
end
