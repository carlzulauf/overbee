# How overbee works, for developers: a tour of its features, with
# diagrams, the details behind them, and what they're built on
class ArchitectureController < ApplicationController
  # Each chapter: its anchor, its name in the contents, and its partial
  CHAPTERS = [
    ["overview", "The big picture"],
    ["ssh", "SSH: one argv, any machine"],
    ["tmux", "tmux as the database"],
    ["terminal", "The terminal"],
    ["editor", "VS Code, stuffed inside"],
    ["rbbot", "rbbot & execute_ruby"],
    ["models", "Ollama vs Claude Code"],
    ["streaming", "Streaming & the CLI"],
    ["desktop", "The desktop app"],
    ["trust", "Sign-in & trust boundaries"],
    ["nix", "Shipping it with Nix"],
    ["references", "Built on"],
  ].freeze

  def show
    @chapters = CHAPTERS
  end
end
