# The test suite, timed end to end as `bin/ci` runs it: parallel_rspec,
# across a process for each physical core, balanced by tmp/parallel_runtime_rspec.log
# once a run has written it. BENCH_SERIAL=1 times plain `rspec` in one
# process too, which takes minutes. Each run's slowest files are reported
# after it, from the runtime log, as what bounds the parallel run.
require "parallel"

module Bench
  module Specs
    RUNTIME_LOG = File.join(ROOT, "tmp/parallel_runtime_rspec.log")

    module_function

    def run
      results = [Bench.measure("specs", "parallel_rspec, #{processes} processes", runs: Bench.runs(3), warmup: 1) do
        Bench.run!(env, "bundle", "exec", "parallel_rspec", "-n", processes.to_s, "spec", log: "specs")
      end]
      if ENV["BENCH_SERIAL"].present?
        results << Bench.measure("specs", "rspec, one process", runs: Bench.runs(1)) do
          Bench.run!(env, "bundle", "exec", "rspec", log: "specs")
        end
      end
      report_slowest_files
      results
    end

    def processes = Integer(ENV.fetch("PARALLEL_TEST_PROCESSORS", Parallel.physical_processor_count))

    # The test environment's own databases, not the suite's (child_env's
    # DATABASE_URL), one for each process
    def env
      Bench.child_env("RAILS_ENV" => "test").except("DATABASE_URL", "BENCH_DIR")
    end

    def report_slowest_files(count = 8)
      return unless File.exist?(RUNTIME_LOG)
      times = File.readlines(RUNTIME_LOG).filter_map do |line|
        file, seconds = line.strip.split(":")
        [file, seconds.to_f] if seconds
      end
      Bench.progress "slowest spec files (a parallel run can't beat the first):"
      times.max_by(count) { it[1] }.each { |file, seconds| Bench.progress format("  %6.2fs  %s", seconds, file) }
    end
  end
end
