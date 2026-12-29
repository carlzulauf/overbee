# Performant tests log

An ongoing record of the test suite's speed: what was measured, what
changed, and what it bought. The goal is a suite that tells us quickly that
overbee behaves as expected: mostly fast unit specs, a handful of
integration ones, and no specs of the libraries we use (other than our
patches to them). Newest entries first.

Measured on frix (32 cores, NixOS) unless noted, with `bundle exec rspec`
in the dev shell. "Wall" is RSpec's "Finished in".

## 2026-12-29: in parallel, and bench:specs

`bin/ci` runs `bundle exec parallel_rspec spec` now: a process for each
core, each with its own database (`storage/test$TEST_ENV_NUMBER.sqlite3`),
which also gives each its own resident Ruby directory, as that's named
for the database. Fresh databases load the schema themselves
(`maintain_test_schema!`). `.rspec_parallel` writes
`tmp/parallel_runtime_rspec.log`, which balances the next run by each
file's time.

The run is bounded by its slowest file, so `claude_reply_spec` (27s) is
split in three around a shared context
(`spec/support/claude_reply_context.rb`): its core, tools and failures;
`claude_reply/approval_spec.rb`; and `claude_reply/sessions_spec.rb`.

`bin/rails bench:specs` times the suite as `bin/ci` runs it, and lists the
slowest files from the runtime log (`BENCH_SERIAL=1` adds a one-process
run).

| run | wall |
|---|---:|
| rspec, one process | 90.6s |
| parallel_rspec -n 16, unbalanced | 29s (claude_reply_spec, one file) |
| parallel_rspec -n 16, claude_reply split | 19s |
| parallel_rspec -n 16, balanced by runtime | **15s** (3 runs) |
| bench:specs, 32 processes | 16.7s median |

The floor is now `resident_spec` (~14.5s alone, ~15s under load), then
`claude_reply_spec` and `chat_reply_spec` (~12s each under load). Those
three run real processes end to end; getting under 10s means making
some of their examples unit specs, or splitting `resident_spec`.

## 2026-12-29: resident's idle timeout, checked sooner

`resident_spec`'s idle example slept 7s, as the resident process checked
its idle limit every 5s whatever the limit. It checks every quarter of
the limit now, up to 5s (unchanged for the real 1 hour), and the spec
polls for the process to end rather than sleeping.

`spec/lib/rbbot/resident_spec.rb`: **20.3s → 14.5s** (3 runs: 14.5, 14.4, 14.7s).

## 2026-12-29: no real SSH in specs

Baseline, on 09648e9: **107.2s wall, 1290 examples**, one process.

Where the time went (summed example time by file):

| file | time | examples |
|---|---:|---:|
| spec/models/claude_reply_spec.rb | 27.4s | 61 |
| spec/lib/rbbot/resident_spec.rb | 20.3s | 22 |
| spec/requests/searches_spec.rb | 16.1s | 7 |
| spec/models/chat_reply_spec.rb | 10.2s | 49 |
| spec/lib/rbbot/tools_spec.rb | 3.5s | 43 |
| everything else | 29.5s | 1108 |

Two search examples took 8s each: rendering a remote project's directory
asked `Host#home`, which ran `ssh carl@remote` for real and waited out its
timeout, twice. Stubbed `Host#home` there, and added
`spec/support/no_real_ssh.rb`, which fails any spec that runs `ssh`, so the
next one is caught rather than passing slowly. Nothing else tripped it.

After: **90.6s wall** (-16.6s, -15%).

Next: `claude_reply_spec` and `chat_reply_spec` (~0.45s an example, likely
polling or sleeps), `resident_spec`'s 7.5s idle-timeout example, and
running the suite in parallel across cores.
