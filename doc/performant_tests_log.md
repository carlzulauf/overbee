# Performant tests log

An ongoing record of the test suite's speed: what was measured, what
changed, and what it bought. The goal is a suite that tells us quickly that
overbee behaves as expected: mostly fast unit specs, a handful of
integration ones, and no specs of the libraries we use (other than our
patches to them). Newest entries first.

Measured on frix (32 cores, NixOS) unless noted, with `bundle exec rspec`
in the dev shell. "Wall" is RSpec's "Finished in".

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
