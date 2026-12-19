module Rbbot
  # How a model's scripts are linted (see Rbbot::Lint), set on the settings
  # page for every model (Setting.lint_mode) and on the Models page for one
  # (LlmModel#effective_lint_mode). Apart from Lint, so naming a mode
  # doesn't load standard.
  #
  # - blocking: standard's offenses reject a script, for the model to send
  #   again
  # - informational: they come back as warnings with its output, and it runs
  # - disabled: standard isn't run; only a syntax error stops a script
  module LintMode
    BLOCKING = "blocking"
    INFORMATIONAL = "informational"
    DISABLED = "disabled"
    ALL = [BLOCKING, INFORMATIONAL, DISABLED]
    DEFAULT = INFORMATIONAL

    LABELS = {BLOCKING => "Blocking", INFORMATIONAL => "Informational", DISABLED => "Disabled"}
    # What each does, for the settings and Models pages
    HINTS = {
      BLOCKING => "Lint offenses stop a script, and the model sends it again.",
      INFORMATIONAL => "Lint offenses come back as warnings with the output, and the script runs.",
      DISABLED => "The linter isn't run. Only a syntax error stops a script."
    }

    # What execute_ruby's description says of linting, if anything
    INSTRUCTIONS = {
      BLOCKING => "Before it runs, the script is checked with standard (Ruby's linter): if it finds offenses, " \
        "the script isn't run, and they come back for you to fix and send the script again. " \
        "Its advice on size and complexity doesn't stop a script. Write in standardrb's style to get scripts run the first time.",
      INFORMATIONAL => "The script is run through a linter as well and any lint issues are returned with the " \
        "output. Try to reduce lint feedback by following the standardrb linting rules.",
      DISABLED => nil
    }

    def self.valid?(mode) = ALL.include?(mode)

    # The mode, or the default for one that isn't
    def self.pick(mode) = valid?(mode) ? mode : DEFAULT
  end
end
