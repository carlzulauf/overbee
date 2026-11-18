# rbbot-gem: activesupport ~> 8.1
# rbbot-doc: ActiveSupport's core extensions and inflections are loaded, so
#   Rails' conveniences work as they do in a Rails app: `present?`, `blank?`,
#   `presence`, `titleize`, `pluralize`, `squish`, `truncate`, `to_sentence`,
#   `index_by`, `deep_symbolize_keys`, `3.days.ago` and so on. They're rbbot's
#   own ActiveSupport, not the project's: to run a project's code, run its
#   commands (`system("bin/rails", "runner", ...)`), rather than requiring its
#   bundle into the script.
require "active_support"
require "active_support/core_ext"
