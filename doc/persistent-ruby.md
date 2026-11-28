# Persistent Ruby processes

The goal: each chat gets one long-running Ruby process on its host. It starts
with the chat's first `execute_ruby` and runs every script after that, so
locals, instance variables, globals, methods, classes and loaded gems carry
over from one script to the next. Scripts run in parallel, each in its own
thread, all changing the same environment. You can attach a Pry REPL to the
process from the browser or from the rbbot CLI, watch the model's scripts
as they run, and query them through an `Execute` constant. A project can
also have a process of its own, not tied to any chat, for interactive work
such as `Execute.init_rails`.

Today every script is a fresh `ruby -` (see `Rbbot::Runner`), run in the
project's dev shell with rbbot's prelude. Measured locally for `puts 1`,
that costs about 300 ms: roughly 120 ms of `nix develop`, 100–120 ms of
prelude (mostly ActiveSupport) and 50–60 ms of Ruby start-up. Nothing
survives between scripts, so every script reloads whatever data it needs.

Status: built, on the persistent-ruby branch (see "As built").

## Progress

- [x] 0. This plan
- [x] 1. Informational linting
- [x] 2. The resident process, one script at a time
- [x] 3. Process records, lifecycle, sidebar and dashboard
- [x] 4. Parallel scripts
- [x] 5. The `Execute` API and `Execute.init_rails`
- [x] 6. The browser REPL and project REPLs
- [x] 7. CLI `/pry`
- [x] 8. Docs, instructions and the system prompt

## Decisions

- **One process per chat, plus optional project processes.** A chat's process
  starts when it first needs it. A project process starts only when you launch
  a project REPL from the project page. That's the place for heavy
  interactive work like `init_rails`.
- **Scripts run in parallel, with no turn-taking.** Each script runs in a
  thread of its own and can change shared state as it runs. The model is told
  this, and given helpers for coordinating. The REPL runs alongside scripts
  too.
- **Locals, ivars and globals are all shared.** Everything is evaluated in
  `TOPLEVEL_BINDING`. Tested on Ruby 4.0.9: 100 parallel scripts each defined
  30 new locals at the same time, and all 3,000 survived. Parallel appends to
  `@ivars` and `$globals` all landed too.
- **A deploy kills every process.** Old processes shouldn't outlive a change to
  how they work. Locally, a process stays in overbee's systemd cgroup (it is
  *not* started through `Host#scoped`), so a restart takes it along. On boot,
  overbee also stops every process it has a record of, on every host, so SSH
  hosts behave the same way. The model is told when it gets a fresh process
  (see "Fresh processes").
- **Idle shutdown after 8 hours** with no script run and no REPL attached. A
  script that's still running counts as activity; leftover background threads
  don't.
- **Memory isn't policed.** Processes can grow big, especially after
  `init_rails`. The sidebar and dashboard show each one's memory, and stopping
  them is up to you.
- **No detection of a changed environment.** Changing the flake, the
  Gemfile.lock or rbbot's extensions takes effect only once the process
  restarts. Users of this feature know that. Hashing those files to offer a
  restart could be added later.
- **Linting is informational.** Only a syntax error stops a script. Nothing is
  autocorrected, and the script runs exactly as written. Warnings go back to
  the model, but each cop only once per chat.
- **The script's value is returned.** The last expression's value comes back
  pretty-inspected (`=> …`), so a script can end with `users.first(3)` instead
  of `pp`.
- **The constant is `Execute`.** `Rbbot` would clash with overbee's own
  `lib/rbbot` once overbee is booted in its own process with `init_rails`.
- **Pry is the REPL.** It's loaded only when a REPL attaches. Its `exit` and
  `exit!` already mean what we want: detach, or kill the process. If Pry turns
  out not to work on Ruby 4.0, IRB is the fallback: it has `ls`,
  `show_source`/`$`, `exit` and `exit!` too, but it's harder to embed.
- **Fork is refused.** `fork` in a multi-threaded process leaves the child
  with only one thread, which may hold locks the dead threads had. `spawn` and
  `system` are fine.

## Design

### The resident process

A Ruby program (`lib/rbbot/resident/server.rb`) runs on the host. It's
started through `Runner::LAUNCH`, so it gets the project's dev shell, its
ruby or rbbot-ruby, and the prelude. It's detached with `setsid`, so it
outlives the client that started it. Locally it stays in overbee's cgroup
(see Decisions). It listens on a Unix socket in a directory only the user can
read:

```
$XDG_RUNTIME_DIR/overbee/ruby/chat-29.sock     # or $TMPDIR/overbee-$UID/ruby/
$XDG_RUNTIME_DIR/overbee/ruby/project-7.sock
```

Next to each socket goes a small JSON file with its pid, its start time, the
ruby it runs, and its chat or project.

When the project has a `Gemfile.lock`, the process calls `Bundler.setup`
before the prelude. Rails then gets the app's own gem versions, and the
prelude uses those of its gems the bundle already has. The gems of rbbot's
extensions that the bundle lacks are added to the load path after it; a
conflict between versions is a warning, not a crash.

The messages on the socket are JSON lines, with an output frame for each
stream:

- `run` {id, source, path, tool_call_id, chat, model, timeout}: run a script.
  Replies stream `stdout`/`stderr` chunks, then a `result` frame with status,
  exit status, value, duration and changes.
- `stop` {id}: stop that run.
- `attach`: the client passes its terminal over the socket with
  `UNIXSocket#send_io`, then forwards `interrupt` and `winch`.
- `status`, `ping`, `shutdown`.

### execute_ruby through the process

`Rbbot::Runner` stays the way to reach a host. For `execute_ruby`, the script
it runs is a small client (`lib/rbbot/resident/client.rb`) instead of the
script itself. The client:

1. Connects to the chat's socket. If there's no socket, it starts the process
   and waits for the socket, holding a lock file so two clients can't both
   start one.
2. Sends `run`, passes output back on its stdout and stderr, and writes the
   result last as a JSON line, which overbee takes off its output.
3. Turns the end of its stdin, which is how overbee stops a run today, into
   `stop`.

The client runs with the host's plain `sh`/`ruby`, not through `nix develop`,
so it doesn't pay the dev shell's cost on every script. For the local host,
overbee can connect to the socket itself.

`read_file`, `edit_file`, `probe`, `activate_skill` and `install_gems` keep
running as one-off processes, the way they do today.

### Evaluating a script

- The source is written to a file (`…/ruby/chat-29/scripts/<script id>.rb`)
  and run with `eval(source, TOPLEVEL_BINDING, path, 1)`. Backtraces point at
  real lines, and Pry's `$` can show the source of methods a script defined.
- The value of the last expression is returned, pretty-inspected and
  truncated, as `=> …`. Nothing is shown for `nil`.
- `SystemExit` is rescued in the script's thread, explicitly: `rescue =>`
  doesn't catch it, and an uncaught one in a thread exits the whole process
  (tested). `exit` and `abort` become the run's exit status. `exit!` still
  kills the process, which the model is told.
- The script's changes are reported: the locals, ivars on main, globals,
  constants and methods it added. This is for the model, and for you watching.

### Parallel scripts

Each run gets a thread and a `ThreadGroup`. Threads inherit the ThreadGroup
and fiber storage of the thread that creates them (tested), so a script's own
threads count as part of it.

- **Ruby output.** `$stdout`, `$stderr`, `STDOUT` and `STDERR` become proxies
  that write to the sink in the current fiber's storage (`Fiber[:execute_sink]`),
  which is the script's, the REPL's, or the process log. That covers `puts`,
  `p`, `warn` and `Logger.new(STDOUT)`.
- **Child processes.** `Kernel#system`, `#spawn`, `` #` ``, `Process.spawn` and
  `IO.popen` (and so `Open3`) are wrapped. Unless the caller passed `out:` or
  `err:`, a child gets the run's own pipes, and it gets its own process group,
  which is recorded on the run.
- **Stop and timeout.** Raise `Interrupt` in every thread of the run's
  ThreadGroup, kill its recorded process groups, and after a grace period
  kill the threads. As a last resort, kill the process, so the next script
  starts fresh.
- **Guards inside scripts.** These raise, each with a hint at what to do
  instead:
  - `fork`, and `Process.fork`;
  - `Dir.chdir` (use `chdir:` on `spawn`/`system`, or absolute paths);
  - `Signal.trap`;
  - reassigning `$stdout`/`$stderr`.

  Changing `ENV` logs a warning.
- **Not captured:** C extensions writing straight to file descriptor 1. That
  goes to the process log.
- **A limit on parallel runs** (8 to start), with the rest queued.

Overbee runs tool calls one at a time today, so it changes too:

- `Rbbot::McpServer` handles each request in a thread of its own, with a lock
  around writing responses.
- `Rbbot::Context` keeps a set of runs, and `#stop` stops them all.
- Approvals and the chat UI handle several scripts waiting or running at once.
- RubyLLM chats: check how RubyLLM 2.2.2 runs a response's tool calls, and
  run them in parallel ourselves if it doesn't.

### Output after a script ends

A thread a script started can keep writing after the script has returned.
That output goes to a buffer on its run, and to the process log. The next
`execute_ruby` in the chat passes the buffer along before its own output, with
a heading naming the run it came from, and clears it. `Execute.threads` lists
leftover threads, with which run started them, so they can be inspected or
killed.

### Fresh processes

When a script finds no process and starts one, the result says so. If the chat
had a process before (there's a `RubyProcess` record for it), the note says
when that one started, how many scripts it ran, and that its state is gone.
When a chat is resumed and its process is gone, the first reply's context gets
the same hint, so the model reloads what it needs instead of hitting a
`NameError`.

### Coordinating shared state

The model is told:

- State persists, and scripts run in parallel against it.
- A local is visible only to scripts parsed after it was assigned. A script
  parsed earlier treats the name as a method call. Ivars and globals are looked
  up when the code runs, so they're safer for data parallel scripts share
  while running.
- Locals aren't visible inside `def`. Ivars on main are, when `self` is main.
  Globals are visible everywhere.
- Read-modify-write (`count += 1`) isn't atomic.
- Don't touch Pry's locals: `_`, `_in_`, `_out_`, `_ex_`, `pry_instance`.

Helpers on `Execute` (below) do the coordinating.

### The `Execute` constant

Defined in every process, for scripts and the REPL alike:

| Method | What it does |
|---|---|
| `Execute.runs` | Recent runs (the last 100 or so), newest first |
| `Execute.run(id)` | One run: `source`, `status`, `started_at`, `duration`, `output`, `value`, `changes`, `tool_call_id`, `chat`, `model`, `threads`, `backtrace`, `stop` |
| `Execute.running` | The runs going right now |
| `Execute.watch` | Prints each run's source and output live until Ctrl-C, like `tail -f`. A Reline prompt can't take output printed above it, so watching blocks. |
| `Execute.changes(id)` | What a run defined |
| `Execute.threads` | Threads left running after their run ended |
| `Execute.once(:key) { … }` | Memoized and thread-safe: the block runs once, even if parallel scripts ask at the same time |
| `Execute.lock(:name) { … }` | A named mutex |
| `Execute.shared` | A `Concurrent::Map` |
| `Execute.forget(:name)` | Sets a local to `nil`, or removes an ivar or global, so its memory can be freed |
| `Execute.init_rails` | Boots the project's Rails app in the process (below) |
| `Execute.idle_for`, `Execute.started_at`, `Execute.memory` | Housekeeping |
| `Execute.restart` | Ends the process; the next script or REPL starts a fresh one |

### `Execute.init_rails`

It looks for `config/environment.rb` in the project's directory or its git
root, and raises `Execute::NotRails` when there's none or it doesn't define a
Rails application. Otherwise it requires it, once. Calling it again returns
the app.

The process starts with the app's bundle when there's a `Gemfile.lock` (see
"The resident process"), so the prelude and the app don't load clashing
versions. Once Rails is booted, each run and each REPL eval is wrapped in
`Rails.application.executor.wrap`, so database connections go back to the
pool and code reloading works. The pool must be at least as big as the limit
on parallel runs. The app's initializers run in the process, including any
that start threads.

### The REPL

The attach program (`lib/rbbot/resident/attach.rb`) runs in a terminal and
hands that terminal to the process over the socket. The process runs
`Pry.start(TOPLEVEL_BINDING, input:, output:)` in a thread whose sink is the
terminal. Reline gets a real terminal, so line editing, history, completion,
`ls` and `$` all work as in a local pry. In the attach program:

- Ctrl-C and window resizes reach the attach program, not the process, so it
  forwards them as `interrupt` and `winch`.
- `exit` ends Pry, the attach program returns, and the process carries on.
- `exit!` kills the process, as `exit-program` does.
- Only one REPL attaches at a time; a second attach is turned away with a
  message.

**In the browser:** a REPL page reuses `TerminalConnection`, which already
takes any command, with the attach program in place of `tmux attach`. On SSH
hosts that goes over `ssh -t`. It opens from the console button. On phones,
completion uses the key bar: a Tab key, and swipe-right sends Tab.

**In the CLI:** `/pry` opens a WebSocket to the same REPL endpoint, with the
CLI's token, puts the terminal in raw mode and passes bytes both ways until
the REPL detaches. The CLI has no slash commands yet, so this adds them.

**Project REPLs:** the project page has a "Ruby REPL" button. It starts or
attaches to the project's own process (`project-7`), which runs no model
scripts. It's the place for `init_rails` and other heavy interactive work.

### Records, sidebar and dashboard

A `RubyProcess` record holds host, project, chat (nil for a project process),
pid, socket, started_at, last_activity_at, script count, status (`running`,
`stopped`, `gone`) and the memory last seen.

- It's created when a process starts, and updated by each run's result and
  by a liveness check every minute or so, which also reads memory.
- On boot, overbee stops every process it has a record of and marks them
  `gone` (see Decisions).
- Changes are broadcast to the project's chats stream and its dashboard.

**Sidebar:** above the active chats, a list of the project's running
processes: the chat's title (or "Project"), its age and memory, a console
button that attaches a REPL, and a kill button.

**Project dashboard:** a card on the project's dashboard (`project_homes#show`)
with the same rows, the project's processes, each with REPL and kill buttons.

### Linting

`Rbbot::Lint` keeps checking syntax with Prism, which fails a script, and
style with standard, which doesn't:

- No autocorrect. `source_run` is the source as written; the column stays for
  old records.
- `Lint/UselessAssignment`, `Style/GlobalVars` and `Lint/Void` are off. They'd
  flag the very patterns persistent state calls for.
- Each warning goes to the model once per chat. A cop already reported in the
  chat's earlier scripts isn't repeated. Every warning is still recorded on
  the Script, for the approval UI and search.
- To update: the `execute_ruby` description, its "The linter corrected the
  script" section, and the "Autocorrected" panel in `ToolCallComponent`.

## Steps

1. **Informational linting** (0.5 d). No autocorrect, failing only on syntax
   errors, the three cops turned off, warnings not repeated within a chat,
   updated tool text and UI. This is useful on its own and can ship first.
2. **The resident process, one script at a time** (2.5–3.5 d). Server, client,
   the socket protocol, eval in `TOPLEVEL_BINDING` with script files, returned
   values, change reports, `SystemExit` handling, `Bundler.setup` first,
   Runner and Context switched over, Stop and timeout, fresh-process notes.
3. **Records and lifecycle** (1.5–2 d). `RubyProcess`, liveness and memory
   checks, idle shutdown, stopping processes on boot, the sidebar list, the
   dashboard card, kill buttons.
4. **Parallel scripts** (3–4 d). Output proxies, wrapped spawning, ThreadGroup
   stop, guards including `fork`, the limit on parallel runs, buffered output
   from leftover threads; in overbee, parallel MCP calls, Context's set of
   runs, several approvals at once, RubyLLM.
5. **`Execute` and `init_rails`** (2–2.5 d). The query methods, `watch`, the
   coordination helpers, `init_rails`, executor wrapping.
6. **The browser REPL and project REPLs** (1.5–2 d). The attach program,
   handing over the terminal, Pry loaded on attach, `TerminalConnection` with a
   REPL command, console buttons, the key bar's Tab, the project page's REPL
   button.
7. **CLI `/pry`** (1.5–2 d). Slash commands, the raw-mode WebSocket terminal,
   token auth on the endpoint.
8. **Docs, instructions and the system prompt** (0.5–1 d). What the model
   needs to know about persistent, parallel state; `doc/rbbot.md`; this doc's
   "As built".

That's about 13–17 days in all. Each step ships on its own. Steps 1–3 give a
persistent process that's useful without a REPL.

## Risks

- **Stopping a script without the process.** `Thread#raise` can't interrupt
  a thread stuck in C code. Then the only remedy is killing the process, and
  every chat script loses its state.
- **Pry on Ruby 4.0** isn't proven. IRB is the fallback (see Decisions).
- **Reline in a non-main thread** traps signals for the whole process while it
  reads a line. That should be harmless, since the terminal's signals reach
  the attach program, but needs checking.
- **Bundler-first start-up** may still hit gems that conflict between the app
  and rbbot's extensions. Those extensions are left out with a warning.
- **Wrapping `Kernel`/`Process` methods** misses anything that calls the
  underlying C functions directly. That output goes to the process log.
- **Development restarts** (`bin/dev`) kill processes too, as deploys do.
  That's consistent, and it means a chat's state goes whenever overbee
  reloads.

## As built

All eight steps were built together, so the resident process was parallel
from the start rather than one script at a time. Where it differs from
the design above:

- **The client attaches too.** There's no separate `attach.rb`:
  `client.rb` has an `attach` mode, as well as `run`, `ensure` (start the
  process if it isn't running, for a REPL), `status` (every process of
  this overbee on the host) and `shutdown`. Its header is its argument,
  as JSON, and the payload (the script, the prelude and the server's
  source, which it needs only to start a process) comes on stdin.
- **overbee always goes through the client**, on this machine too,
  rather than connecting to the socket itself. It's one path, and costs
  about 50 ms.
- **One directory for each overbee.** Sockets go in
  `$XDG_RUNTIME_DIR/overbee/ruby/<instance>/`, where the instance is a
  hash of the environment and database path, so development, production
  and a worktree's dev server on one machine don't share a chat's
  process (chat ids clash between them).
- **The terminal is sent once the process asks.** A descriptor passed
  with `send_io` rides on a byte, which the request's `gets` would
  read, so the server answers `attach` with `send_terminal`, and only
  then does the client send it.
- **The bundle comes first, before any gem's required.** `json`, `time`
  and the like are gems a bundle may lock at other versions, so the
  server sets up the bundle at its very top (`ExecuteBundle`), from a
  `gems.txt` the client writes, before it requires anything. The
  prelude a resident process gets leaves out `gem` activations
  (`Extensions.prelude(resident: true)`), as the server activates them,
  or adds their load paths after the bundle's.
- **`$stdout = x` in a script is the script's own**, rather than
  refused: a `trace_var` moves it into the fiber's storage and puts the
  proxy back, so capturing output with a StringIO works and doesn't
  touch other scripts. `exec` is refused too, as it would replace the
  process.
- **Run ids are overbee's script ids**, so `Execute.run(1234)` is the
  script the chat shows as 1234.
- **Output after a script ends** comes before the next script's output,
  as stdout, between `[output from run 1234's threads, after it ended]`
  and `[end of run 1234's output]`.
- **Pry is an extension gem** (`lib/rbbot/ext/pry.rb`, with nothing but
  its `rbbot-gem` line), so the probe installs it on hosts, rbbot-ruby
  has it, and overbee's own bundle has it for development and test.
  Ctrl-C reaches Pry as `interrupt`, and a resize as `winch`, which the
  process sends itself so Reline sees it.
- **The REPL page is the terminal page**, without tmux's windows or
  Copy text, with an End process button. Its socket starts the process
  if it isn't running. The project's REPL button is beside New chat in
  the sidebar; a chat's is in its ⋮ menu and on its row in the list.
- **Parallel tool calls in overbee:** the MCP server answers each
  request on a thread of its own; RubyLLM chats run tool calls with
  `concurrency: :threads`; `Context` keeps each thread's tool call and
  approver, and a set of runs that Stop stops. Claude Code only runs a
  turn's MCP calls at once for tools it's told are read-only, so
  `execute_ruby`, `read_file` and `search_scripts` say so (`readOnlyHint`);
  `edit_file` doesn't, so edits never race.
- **The tool call shows what the model reads:** the `=> …` value, what
  the script defined, and the fresh-process note, under its Output.
- **The system prompt** gets a line in its Environment section only
  when the chat's process is gone, in words that don't change, so the
  prompt stays the same reply to reply for the cache.

Not done, or known to be rough:

- Swipe-right for Tab on phones. The key bar's Tab key works.
- Threads a library starts lazily during a script, as Active Record's
  pool reaper is on the first query after `init_rails`, are that
  script's: they're listed by `Execute.threads`, and stopping that
  script would kill them.
- On an SSH host, `$XDG_RUNTIME_DIR` is removed when the user's last
  session ends, unless lingering is on, which takes the sockets with it.
  The processes then can't be reached, and end after 8 idle hours.
- The architecture page still shows the one-off runner's path.
