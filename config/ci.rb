# Run using bin/ci

CI.run do
  step "Setup", "bin/setup --skip-server"

  step "Style: Ruby", "bundle exec standardrb"

  step "Security: Importmap vulnerability audit", "bin/importmap audit"

  step "Build: Tailwind CSS", "bin/rails tailwindcss:build"

  step "Tests: RSpec", "bundle exec rspec"

  # With its own bundle, outside the one bin/ci runs in
  Bundler.with_unbundled_env do
    step "Tests: rbbot CLI", "cd rbbot-cli && (bundle check || bundle install) && bundle exec rspec"
  end
end
