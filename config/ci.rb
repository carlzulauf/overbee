# Run using bin/ci

CI.run do
  step "Setup", "bin/setup --skip-server"

  step "Style: Ruby", "bundle exec standardrb"

  step "Security: Importmap vulnerability audit", "bin/importmap audit"

  step "Build: Tailwind CSS", "bin/rails tailwindcss:build"

  step "Tests: RSpec", "bundle exec rspec"

  step "Tests: rbbot CLI", "cd rbbot-cli && (bundle check || bundle install) && bundle exec rspec"
end
