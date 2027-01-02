# Performant tests log

Status: ongoing, by design: each round of work on the suite adds an entry.

An ongoing record of the test suite's speed: what was measured, what
changed, and what it bought. The goal is a suite that tells us quickly that
overbee behaves as expected: mostly fast unit specs, a handful of
integration ones, and no specs of the libraries we use (other than our
patches to them). Newest entries first.

Measured on frix (32 cores, NixOS) unless noted, with `bundle exec rspec`
in the dev shell. "Wall" is RSpec's "Finished in".

## 2026-12-30: flaky specs, and bench:flaky

Flaky specs now get checked every round: they cost a whole re-run each,
plus the time spent investigating a false failure. Sources: repeated
suite runs (`bin/rails bench:flaky`, new: the suite `BENCH_RUNS` times,
with each failing example's count, and its runs' output kept in
`tmp/bench_flaky/`), and recent PRs mentioning flakes.

Baseline, on 46ce4ad: 1318 examples, **10–12s** (16 processes, 6 runs),
with 1 failure in 6 runs.

**`resident/processes_spec.rb:68`, IRB on the REPL's terminal.** Reported
as flaky under parallel load in #38, #40 and #42; it passed alone. Not a
spec timing problem but a real bug in the resident server. IRB's input
method opens IOs of its own on STDIN's and STDOUT's descriptors, and
`STDOUT` there is a `Stream`, which hands on `to_i` to the REPL's
terminal. The server swapped in the terminal, orphaning those IOs, and
whenever they were garbage collected they closed the terminal's
descriptor under IRB. On a busy machine that happened mid-session, so the
typed line went unread and the REPL ended. Otherwise it happened as the
REPL detached, which logged `Errno::EBADF` in every IRB session (51 in
one stress run). The orphans no longer close what they don't own
(`autoclose = false`). The example now runs `GC.start` in the process
while the REPL is attached. That fails 4/4 without the fix and passes
4/4 with it, where before it failed about 1 run in 30 under load. The
`repl` helper also waits for the prompt to settle and for a fresh prompt
after the typed line, as a busy machine can draw IRB's first prompt
twice.

**`project_launch_spec.rb:30`**, seen in this round's runs (1 in 6):
removing the throwaway home hit `ENOTEMPTY`, because `tmux kill-server`
returns before the server and its shells stop writing there. Now it
waits for the server's socket to go, then retries the removal for up to
5s.

After: 8 suite runs in a row, **0 failures**, 10–11s.

## 2026-12-29: OmniAuth into Rails' log

OmniAuth logged a DEBUG line to STDOUT for every sign-in, burying the
specs' progress and failures. `OmniAuth.config.logger = Rails.logger`
sends them to `log/<env>.log`. Suite unchanged: 10s, 1290 examples.

On scaling: nothing about the parallel run is fixed to frix. The process
count is `Parallel.physical_processor_count` wherever it runs: 16 here,
8 on an 8-core/16-thread machine, the runner's cores on GitHub (CI's
spec step went 2m46s → 1m44s with #27). With fewer cores the total work
(~90s of CPU) matters more than the slowest file, so the next wins are
the expensive end-to-end examples themselves, which helps everywhere.
Worth measuring `bench:specs` on an 8-core machine next round.

## 2026-12-29: the slowest files split, a process per physical core

With the suite in parallel, the slowest files set the wall time. Split
them around shared contexts, each half ~7s alone:

- `resident_spec` → scripts, and `resident/processes_spec.rb` (lives
  and REPLs), sharing `spec/support/resident_context.rb`
- `chat_reply_spec` → the reply, and
  `chat_reply/failing_and_compacting_spec.rb`, sharing
  `spec/support/chat_reply_context.rb`
- `claude_reply_spec`'s tools → `claude_reply/tools_spec.rb`

Still 1290 examples, the same ones (checked by description), with no line
of the originals lost except their header comments, which moved to the
contexts.

frix has 16 cores and 32 threads. Processes vs wall (`Took`, rounded):

| processes | wall |
|---:|---:|
| 12 | 10–11s |
| 16 | 10s |
| 24 | 11s |
| 32 | 11–13s, and one run in ~6 had 91 failures (contention) |

So `bin/ci` and `bench:specs` run a process per physical core
(`Parallel.physical_processor_count`), not per thread. A plain
`bundle exec parallel_rspec` still uses every thread unless
`PARALLEL_TEST_PROCESSORS` is set.

`bench:specs`, 16 processes: **11.0s median** (5 runs, p90 11.2s), from
16.7s. Each file runs ~1.5× slower under load than alone, and each
process boots for ~1.2s. The floor is the ~7.5s files: `resident_spec`,
`claude_reply/tools_spec`, `chat_reply_spec`.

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
