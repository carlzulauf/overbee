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

    FLAKY_LOGS = File.join(ROOT, "tmp/bench_flaky")

    # bench:flaky: the suite, as bin/ci runs it, BENCH_RUNS times (5), with
    # the examples that failed in any run, and how often. A flaky example
    # fails some runs and not others; one that fails every run is broken.
    # Each run's output is kept in tmp/bench_flaky/, for the failures' detail.
    def flaky
      runs = Bench.runs(5)
      FileUtils.rm_rf(FLAKY_LOGS)
      FileUtils.mkdir_p(FLAKY_LOGS)
      failures = Hash.new(0)
      runs.times do |index|
        log = File.join(FLAKY_LOGS, "run-#{index + 1}.log")
        started = Bench.clock
        system(env, "bundle", "exec", "parallel_rspec", "-n", processes.to_s, "spec", chdir: ROOT, unsetenv_others: true,
          in: File::NULL, out: log, err: [:child, :out])
        failed = File.read(log).scan(/^rspec (\.\/spec\/\S+ # .*)$/).flatten.uniq
        failed.each { failures[it] += 1 }
        Bench.progress format("flaky: run %d of %d, %.1fs, %d failed", index + 1, runs, Bench.clock - started, failed.size)
      end
      report_flaky(failures, runs)
    end

    def report_flaky(failures, runs)
      if failures.empty?
        puts "No example failed in #{runs} runs."
        return
      end
      puts "Failed in #{runs} runs (details in #{FLAKY_LOGS}):"
      failures.sort_by { -it[1] }.each do |example, count|
        puts format("  %d/%d %s  rspec %s", count, runs, (count == runs) ? "broken" : "flaky ", example)
      end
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
