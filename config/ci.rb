# Run using bin/ci

require "parallel"

CI.run do
  step "Setup", "bin/setup --skip-server"

  step "Style: Ruby", "bundle exec standardrb"

  step "Security: Gem audit", "bin/bundler-audit"
  step "Security: Importmap vulnerability audit", "bin/importmap audit"
  step "Security: Brakeman code analysis", "bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error"

  step "Build: Tailwind CSS", "bin/rails tailwindcss:build"

  # A process for each physical core, each with its own database
  # (config/database.yml). Hyperthreads add contention more than speed: on
  # 16 cores and 32 threads, 32 processes were slower, and flaky.
  step "Tests: RSpec", "bundle exec parallel_rspec -n #{Parallel.physical_processor_count} spec"

  # With its own bundle, outside the one bin/ci runs in
  Bundler.with_unbundled_env do
    step "Tests: rbbot CLI", "cd rbbot-cli && (bundle check || bundle install) && bundle exec rspec"
  end
end
