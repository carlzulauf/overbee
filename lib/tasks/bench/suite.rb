# Overbee's benchmarks (see lib/tasks/bench.rake). Each case runs several
# times and is reported by its median and p90, in milliseconds.
#
# The rake process only orchestrates. What's timed runs in processes of its
# own, against a database of the suite's own (a temporary directory's, by
# DATABASE_URL), so a run never touches development's or native's, and
# never shares bootsnap's cache with them.
require "fileutils"
require "json"
require "rbconfig"
require "socket"
require "time"
require "tmpdir"

module Bench
  ROOT = File.expand_path("../../..", __dir__)

  Result = Struct.new(:group, :name, :samples, :error) do
    def key = "#{group}: #{name}"

    def median
      return if samples.empty?
      sorted = samples.sort
      middle = sorted.size / 2
      sorted.size.odd? ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2.0
    end

    # Nearest rank
    def p90
      return if samples.empty?
      sorted = samples.sort
      sorted[(0.9 * sorted.size).ceil - 1]
    end

    def min = samples.min

    def to_h
      {group:, name:, unit: "ms", samples: samples.map { it.round(2) }, median: median&.round(2), p90: p90&.round(2),
       min: min&.round(2), error:}.compact
    end

    def self.from_h(hash)
      new(group: hash["group"], name: hash["name"], samples: hash["samples"] || [], error: hash["error"])
    end
  end

  # The groups, in the order `bench` runs them
  GROUPS = {
    "boot" => -> { Boot.run },
    "server" => -> { Boot.server },
    "requests" => -> { in_app("requests") },
    "rbbot" => -> { in_app("rbbot") },
    "specs" => -> { Specs.run }
  }

  # What a child shouldn't inherit from the rake process, which set some of
  # these itself (config/boot.rb sets PORT)
  CLEARED = %w[RAILS_ENV RACK_ENV PORT PIDFILE DATABASE_URL DISABLE_BOOTSNAP RUBYOPT BENCH_OUT]

  module_function

  def suite(groups)
    started = clock
    prepare_database
    results = groups.flat_map do |group|
      GROUPS.fetch(group).call
    rescue => e
      [Result.new(group:, name: "(the group)", samples: [], error: "#{e.class}: #{e.message}")]
    end
    report(results)
    save(results, ENV["BENCH_JSON"]) unless ENV["BENCH_JSON"].to_s.empty?
    progress format("done in %.0fs", clock - started)
  ensure
    cleanup
  end

  # BENCH_RUNS sets every case's runs, for a quick look (1) or a steadier one
  def runs(default) = Integer(ENV.fetch("BENCH_RUNS", default))

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Times the block, runs times, after warmup runs that aren't timed. before
  # runs ahead of each timed run, untimed. A self_timed block returns its own
  # milliseconds, for a case that has to clean up after what it times. A
  # block that raises ends its case, which reports the error with the
  # samples it had.
  def measure(group, name, runs:, warmup: 0, before: nil, self_timed: false)
    progress "#{group}: #{name}"
    samples = []
    warmup.times { yield }
    runs.times do
      before&.call
      started = clock
      value = yield
      samples << (self_timed ? value : (clock - started) * 1000)
    end
    Result.new(group:, name:, samples:)
  rescue => e
    Result.new(group:, name:, samples:, error: "#{e.class}: #{e.message}")
  end

  def progress(message)
    warn "bench: #{message}"
  end

  # The suite's own directory, made for the run (or BENCH_DIR, which a child
  # is given), with its database and logs
  def dir
    @dir ||= (ENV["BENCH_DIR"] unless ENV["BENCH_DIR"].to_s.empty?) || Dir.mktmpdir("overbee-bench").tap { @made_dir = true }
  end

  def cleanup
    return unless @made_dir
    if ENV["BENCH_KEEP"].to_s.empty?
      FileUtils.rm_rf(dir)
    else
      progress "kept #{dir}"
    end
  end

  def database_url = "sqlite3:#{File.join(dir, "bench.sqlite3")}"

  def prepare_database
    return if File.exist?(File.join(dir, "bench.sqlite3"))
    progress "loading the schema into #{dir}"
    run!(child_env("RAILS_ENV" => "native"), RbConfig.ruby, "bin/rails", "db:schema:load", log: "schema")
  end

  def child_env(extra = {})
    ENV.to_h.reject { |key, _| key.start_with?("BOOTSNAP_") || CLEARED.include?(key) }
      .merge("DATABASE_URL" => database_url, "BENCH_DIR" => dir).merge(extra)
  end

  def log_path(name) = File.join(dir, "#{name}.log")

  def spawn(env, *argv, log:)
    Process.spawn(env, *argv, chdir: ROOT, unsetenv_others: true, in: File::NULL, out: [log_path(log), "a"],
      err: [:child, :out], pgroup: true)
  end

  # Runs argv to its end, raising with its log's tail if it fails
  def run!(env, *argv, log:)
    _, status = Process.wait2(spawn(env, *argv, log:))
    fail!("#{argv.drop(1).join(" ")} failed (#{status})", log) unless status.success?
  end

  def fail!(message, log)
    tail = File.exist?(log_path(log)) ? File.readlines(log_path(log)).last(15).join : ""
    raise "#{message}, its log ending:\n#{tail}"
  end

  # A group timed inside the app (lib/tasks/bench/app.rb), in BENCH_ENV, or
  # native as the desktop app runs it. Its results come back as JSON.
  def in_app(group)
    environment = ENV.fetch("BENCH_ENV", "native")
    out = File.join(dir, "#{group}.json")
    progress "#{group}: starting the app (#{environment})"
    run!(child_env("RAILS_ENV" => environment, "BENCH_OUT" => out), RbConfig.ruby, "bin/rails", "runner",
      "lib/tasks/bench/app.rb", group, log: group)
    load_results(out)
  end

  def write_results(path, results)
    File.write(path, JSON.generate(results.map(&:to_h)))
  end

  def load_results(path)
    JSON.parse(File.read(path)).map { Result.from_h(it) }
  end

  def report(results)
    rows = results.map { |result| [result.key, result.samples.size.to_s, ms(result.median), ms(result.p90), ms(result.min)] }
    header = ["case", "runs", "median", "p90", "min"]
    widths = header.each_index.map { |i| [header, *rows].map { it[i].size }.max }
    line = ->(cells) { cells.each_with_index.map { |cell, i| i.zero? ? cell.ljust(widths[i]) : cell.rjust(widths[i]) }.join("  ") }
    puts line.call(header)
    puts widths.map { "-" * it }.join("  ")
    results.zip(rows).each do |result, row|
      puts line.call(row)
      puts "  #{result.error.gsub("\n", "\n  ")}" if result.error
    end
  end

  def ms(value) = value ? format("%.1fms", value) : "-"

  def save(results, path)
    meta = {
      at: Time.now.iso8601,
      git: `git -C #{ROOT} rev-parse --short HEAD`.strip + (`git -C #{ROOT} status --porcelain`.strip.empty? ? "" : "-dirty"),
      ruby: RUBY_DESCRIPTION,
      host: Socket.gethostname,
      env: ENV.fetch("BENCH_ENV", "native"),
      runs: ENV["BENCH_RUNS"]
    }.compact
    File.write(path, JSON.pretty_generate(meta:, results: results.map(&:to_h)))
    progress "saved #{path}"
  end

  # Two saved runs' medians side by side, matched by case
  def compare(a, b)
    abort "usage: bin/rails 'bench:compare[before.json,after.json]'" unless a && b
    before, after = [a, b].map { |path| JSON.parse(File.read(path)) }
    [before, after].zip([a, b]).each { |run, path| puts "#{path}: #{run["meta"].values_at("git", "at", "env").join(", ")}" }
    olds = before["results"].to_h { ["#{it["group"]}: #{it["name"]}", it] }
    news = after["results"].to_h { ["#{it["group"]}: #{it["name"]}", it] }
    rows = (olds.keys | news.keys).map do |key|
      old, new = olds.dig(key, "median"), news.dig(key, "median")
      change = (old && new && old.positive?) ? format("%+.1f%%", (new - old) / old * 100) : ""
      [key, ms(old), ms(new), change]
    end
    header = ["case", File.basename(a), File.basename(b), "change"]
    widths = header.each_index.map { |i| [header, *rows].map { it[i].size }.max }
    [header, widths.map { "-" * it }, *rows].each do |cells|
      puts cells.each_with_index.map { |cell, i| i.zero? ? cell.ljust(widths[i]) : cell.rjust(widths[i]) }.join("  ")
    end
  end
end

require_relative "boot"
require_relative "specs"
