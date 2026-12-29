require_relative "lib/rbbot_cli/version"

Gem::Specification.new do |spec|
  spec.name = "rbbot-cli"
  spec.version = RbbotCli::VERSION
  spec.summary = "A terminal interface to overbee's rbbot chats"
  spec.description = "rbbot's chats in a terminal, beside overbee's web UI: a client of overbee's API and Action Cable."
  spec.authors = ["Carl Zulauf"]
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.4"

  spec.files = Dir["lib/**/*.rb", "exe/*"]
  spec.bindir = "exe"
  spec.executables = ["rbbot"]
  spec.require_paths = ["lib"]

  spec.add_dependency "kramdown", "~> 2.5"
  spec.add_dependency "kramdown-parser-gfm", "~> 1.1"
  spec.add_dependency "rouge", "~> 5.1"
  spec.add_dependency "unicode-display_width", "~> 3.1"
  spec.add_dependency "websocket-driver", "~> 0.9", ">= 0.9.2"
end
