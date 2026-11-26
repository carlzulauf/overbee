# How overbee works, for developers: a page of flow charts, each with the
# details under it, and links to what it's built on (app/views/architecture)
class ArchitectureController < ApplicationController
  # The page's sections, in order, as [id, title], for its contents and its
  # partials (architecture/_<id>)
  SECTIONS = [
    ["ssh", "SSH"],
    ["execute-ruby", "execute_ruby"],
    ["models", "Claude & other models"],
    ["editor", "VS Code"],
    ["terminal", "Terminal"],
    ["tmux", "tmux"],
    ["live", "Live updates & CLI"],
    ["desktop", "Desktop app"],
    ["nix", "Nix & deploy"],
    ["security", "Security"],
    ["references", "References"],
  ].freeze

  def show
    @sections = SECTIONS
  end
end
