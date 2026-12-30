# Overbee's benchmarks (lib/tasks/bench/):
#
#     bin/rails bench                  # every group, in order
#     bin/rails bench:boot             # `rails runner nil`, development and native
#     bin/rails bench:server           # `rails server` to its first /up, native
#     bin/rails bench:requests         # pages, inside the app
#     bin/rails bench:rbbot            # Markdown, lint, a script's round trip
#     bin/rails bench:specs            # the test suite, as bin/ci runs it
#     bin/rails bench:flaky            # the suite BENCH_RUNS times (5), tallying failures
#     bin/rails 'bench:compare[a.json,b.json]'
#
# Boot and the server run with bootsnap warm, cold and off. Settings:
#
#     BENCH_RUNS=n       every case's runs, for a quick look or a steadier one
#     BENCH_ENV=env      the environment requests and rbbot run in (native)
#     BENCH_JSON=path    saves the run, for bench:compare
#     BENCH_KEEP=1       keeps the run's directory: its database and logs
#     BENCH_SERIAL=1     bench:specs times one-process rspec too (minutes)
groups = %w[boot server requests rbbot specs]

desc "Run every benchmark (#{groups.join(", ")})"
task :bench do
  require_relative "bench/suite"
  Bench.suite(groups)
end

namespace :bench do
  {
    "boot" => "Time booting, in development and native, with bootsnap warm, cold and off",
    "server" => "Time from starting a native server to its first /up, with bootsnap warm, cold and off",
    "requests" => "Time the pages, inside the app (BENCH_ENV, or native)",
    "rbbot" => "Time rbbot's Markdown, lint and a script's round trip, inside the app",
    "specs" => "Time the test suite, in parallel as bin/ci runs it (BENCH_SERIAL=1: in one process too)"
  }.each do |group, description|
    desc description
    task group do
      require_relative "bench/suite"
      Bench.suite([group])
    end
  end

  desc "Run the suite BENCH_RUNS times (5), as bin/ci does, and list the examples that failed in any run"
  task :flaky do
    require_relative "bench/suite"
    Bench::Specs.flaky
  end

  desc "Compare two runs saved with BENCH_JSON"
  task :compare, [:before, :after] do |_, args|
    require_relative "bench/suite"
    Bench.compare(args[:before], args[:after])
  end
end
