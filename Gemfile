source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.4", ">= 8.1.4.1"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use sqlite3 as the database for Active Record
gem "sqlite3", ">= 2.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Use Tailwind CSS [https://github.com/rails/tailwindcss-rails]
gem "tailwindcss-rails"
# Views built from components, styled with daisyUI [https://viewcomponent.org]
gem "view_component"

# Sign in with underbee
gem "omniauth"
gem "omniauth_openid_connect"
gem "omniauth-rails_csrf_protection"

# Framing for the terminal WebSocket, which runs on a hijacked Puma socket
gem "websocket-driver"

# rbbot: talks to the models, lints their Ruby in process, and renders their
# Markdown with highlighted code
gem "ruby_llm"
gem "standard", require: false
gem "commonmarker"
gem "rouge"
# rbbot's connectors: a client of MCP servers, with their OAuth sign-in
gem "mcp", "~> 1.15"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[windows jruby]

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[mri windows], require: "debug/prelude"
  gem "rspec-rails"
  # The REPL in rbbot's Ruby processes (lib/rbbot/ext/pry.rb), as it loads in overbee's own
  gem "pry", "~> 0.16", require: false
  # Static analysis for security vulnerabilities [https://brakemanscanner.org/] (bin/brakeman)
  gem "brakeman", require: false
  # Audits gems for known security defects (bin/bundler-audit)
  gem "bundler-audit", require: false
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"
end

group :test do
  # Blocks real HTTP, so underbee can be stubbed
  gem "webmock", require: false
  # Runs the specs across processes (bin/rspec-parallel)
  gem "parallel_tests"
end
