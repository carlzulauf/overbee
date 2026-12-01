# How overbee works, for developers: a tour of its features, with
# diagrams, the details behind them, and what they're built on
class ArchitectureController < ApplicationController
  # Public, linked from the sign-in page. Signed-in visitors still get their header.
  skip_before_action :require_sign_in!, :recheck_if_due!
  before_action { sign_in_locally! if Overbee.open? && !signed_in? }

  # Each chapter: its anchor, its name in the contents, and its partial
  CHAPTERS = [
    ["overview", "The big picture"],
    ["ssh", "SSH: one argv, any machine"],
    ["tmux", "tmux as the database"],
    ["terminal", "The terminal"],
    ["editor", "VS Code, stuffed inside"],
    ["rbbot", "rbbot & execute_ruby"],
    ["resident", "Resident Ruby & REPLs"],
    ["media", "Attachments & media"],
    ["models", "Ollama vs Claude Code"],
    ["streaming", "Streaming & the CLI"],
    ["desktop", "The desktop app"],
    ["trust", "Sign-in & trust boundaries"],
    ["nix", "Shipping it with Nix"],
    ["references", "Built on"]
  ].freeze

  def show
    @chapters = CHAPTERS
  end
end
