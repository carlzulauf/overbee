# Claude too

rbbot with Claude's models, Opus and Sonnet, on my own subscriptions: the
personal Pro plan, and the work Team plan. The model gets rbbot's tools and
nothing else, and works the way rbbot's other models do. Connectors, such
as N2's and monday's, come as rbbot tools (see `../ongoing/mcp.md`), so
Claude gets them the same way.

Status: complete. Built, and in daily use on nax with both subscriptions
(see On nax, under As built). The plan comes first, then "As built", with
the details and where they differ, then the questions that came up and how
they were decided.

## Progress

Decided before starting: the spikes and fixtures use the personal login
with Sonnet, and step 5, on nax, is mine to do by hand. Effort and the
API-equivalent cost were left out at first, and added once the open
questions were answered (see Decided).

- [x] 0. Spikes, and fixtures recorded from real runs
- [x] 1. The server: the `claude` kind, `config_dir`, `auth status`, models, the Models page
- [x] 2a. `bin/rbbot-mcp-bridge` and `Rbbot::McpServer`
- [x] 2b. `ClaudeCli`, `ClaudeReply` on auto-run, recording, figures, caps, the init check, the fake `claude`
- [x] 3. Approval, Stop and restarts
- [x] 4. Sessions and switching, `/name`, usage limits
- [x] Docs: this plan's findings, and `doc/completed/rbbot.md`'s "As built"
- [x] Effort, picked per chat beside the model, and each reply's API-equivalent cost kept
- [x] 5. nax (by hand): `claude-code` in its packages, the two logins, and both in use (see On nax)

## Why the CLI

There are three ways to reach Claude from rbbot:

| Way | Pays with | Verdict |
| - | - | - |
| An API key, through RubyLLM's Anthropic provider, or OpenRouter | Tokens, at API prices | Works today through OpenRouter, but doesn't use a subscription |
| The subscription's OAuth token, taken out of Claude Code and sent from RubyLLM | The subscription | Forbidden, and Anthropic enforces it |
| **The `claude` binary in print mode (`claude -p`), signed in as me, with rbbot's tools served to it over MCP** | **The subscription** | **This plan** |

t3code does the same: its Claude provider runs the Claude Agent SDK, which
starts the installed `claude` and uses whatever `claude auth login` stored.
It never handles a token itself. The Agent SDK is only for TypeScript and
Python, and its docs say that from any other language you run the CLI as a
subprocess with `-p` and stream JSON, which is what overbee will do.

### The terms

From [Legal and compliance](https://code.claude.com/docs/en/legal-and-compliance):

- OAuth is "intended exclusively for purchasers of Claude Free, Pro, Max,
  Ultra, Team, and Enterprise subscription plans and is designed to support
  ordinary use of Claude Code and other native Anthropic applications."
- Third-party developers may not offer Claude.ai login in their apps, route
  requests through subscription credentials for their users, or "collect,
  store, or intermediate Claude.ai credentials or session tokens."
- That doesn't prevent "an end user from signing in to the unmodified Claude
  Code binary with their own Claude subscription", and the plans' advertised
  limits "assume ordinary, individual usage of Claude Code and the Agent SDK."

So the design keeps to these rules:

- **The binary is Anthropic's, unmodified,** from nixpkgs.
- **I sign in through Anthropic's own flow,** with `claude auth login` in a
  terminal on nax. Overbee never sees, stores or passes along a token. It
  only tells `claude` which config directory to use.
- **One user, me,** for my own work.
- **No `--bare`.** It looks like the flag for this, but it never reads the
  OAuth login, so it only works with an API key.

What isn't spelled out is a harness that replaces Claude Code's whole system
prompt and tool set. That's what this is, and Anthropic says it may enforce
without notice, so the risk is low but not zero. The Team plan falls under
the Commercial Terms, and whether my work seat may be used on personal
projects is my employer's question, not Anthropic's, and my employer says
it may be used for anything.

### What's been tried

On this machine, with `claude` 2.1.326 and the Pro login:

- With `--tools ""`, `--strict-mcp-config`, `--setting-sources ""`,
  `--disable-slash-commands` and `--system-prompt`, the session's tool list
  was empty, with no skills or slash commands, and `apiKeySource` was
  `"none"`, which means the subscription.
- With a 20-line Ruby MCP server (stdio) offering `execute_ruby`, the tool
  list was exactly `["mcp__rbbot__execute_ruby"]`. Sonnet 5.5 called it with
  `puts RUBY_VERSION`, the server ran it, and the model answered from the
  output.
- **`--strict-mcp-config` holds.** The account's claude.ai connectors,
  which Claude Code otherwise loads in the background during a reply, stay
  out: after a tool call that slept 8 seconds, the model still had only
  `mcp__rbbot__execute_ruby`.
- **Each MCP `tools/call` carries the model's tool use id**, as
  `params._meta["claudecode/toolUseId"]` (`toolu_…`), the same id as the
  `tool_use` block in the stream. Two parallel calls each had their own. So
  a call that reaches overbee's tools can be matched to its `ToolCall`
  record exactly.
- The stream (`--output-format stream-json --verbose
  --include-partial-messages`) has everything the chat needs: `system/init`,
  raw `stream_event`s (`message_start`, `content_block_delta` with
  `text_delta` and `input_json_delta`, `message_delta`), an `assistant`
  event per API message with its content and `usage`, a `user` event with
  each tool result, a `rate_limit_event` with the five-hour and weekly
  windows' use, and a `result` with `session_id`, `stop_reason`,
  `terminal_reason`, `usage`, and `modelUsage[model].contextWindow`
  (1000000 for Sonnet 5.5).
- `claude auth status --json` says whether a config directory is signed in,
  with `subscriptionType` (`pro`), `email`, `orgName` and `loginExpiresAt`.

### What the spikes found

Step 0's spikes, with `claude` 2.1.326, the Pro login and Sonnet 5.5. The
streams they recorded, scrubbed, are the specs' fixtures, in
`spec/fixtures/files/claude/`.

- **Every flag in the command exists** and does what's said here.
  `--permission-prompts none` denies anything that would ask. `--mcp-config`
  and `--allowedTools` take several values, so each gets one, followed by
  another flag. `--settings` applies even with `--setting-sources ""`.
- **A long call needs the server's `timeout`.** With `MCP_TOOL_TIMEOUT` at a
  day, a call that said nothing was still abandoned at exactly 30 minutes,
  with an error result for the model and no cancel to the server: that's a
  separate idle limit, for stdio servers. `"timeout": 86400000` on the
  server's entry in `--mcp-config` raises both limits, and a call held 35
  minutes finished. So does the server sending `notifications/progress`.
- **Parallel calls come one after another anyway.** Claude Code sends the
  second `tools/call` only once the first is answered, unless a tool says
  it's `readOnlyHint`, which rbbot's don't. A slow first call didn't bother
  it. Every `tool_use` of a message reached the stream before its first
  `tools/call` did.
- **Thinking text needs `--thinking-display summarized`**, which `--help`
  doesn't list. Without it, the thinking blocks are empty and only
  `system/thinking_tokens` counts come. `showThinkingSummaries` in
  `--settings` is ignored in print mode. With it, `content_block_delta`
  carries `thinking_delta` text as the API's does.
- **What the model gets besides rbbot's prompt and tools**, read from the
  session file, which records what was sent:
  - A line before the prompt: "You are a Claude agent, built on
    Anthropic's Claude Agent SDK."
  - Two deferred tools not in init's list: a placeholder, and `advisor`,
    which asks Opus. `CLAUDE_CODE_DISABLE_ADVISOR_TOOL=1` removes it.
  - Auto memory, even with `--setting-sources ""`.
    `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1` turns it off (init's `memory_paths`
    is then `null`).
  - No CLAUDE.md files. `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1` makes sure.
  - An environment block (the working directory, platform, shell, OS), the
    model's name, the date, and a reminder with the account's email.
    Nothing found turns these off. They're harmless, so they stay.
- **Killed mid-call, Claude Code closes the call itself.** TERM to the
  process group: the bridge dies, the call gets a "Connection closed" error
  result in the stream, and `claude` exits 143 with no `result`. KILL: the
  session file ends on the open `tool_use`, and `--resume` adds a result
  saying the call was interrupted and its outcome unknown, which the model
  then reads. Either way, overbee finishes its own `ToolCall`, and a stream
  that ends with no `result` is an interrupted reply. Closing stdin early
  doesn't stop a turn, so Stop needs the signal.
- **`--resume` with another `--model` works**, keeping the history.
  `result.modelUsage` is the whole session's, across resumes, so only its
  `contextWindow` is read. `result.usage` is this run's.
- **Signed out**, `claude -p` gives a normal init, an assistant message
  "Not logged in · Please run /login" with `error: "authentication_failed"`,
  and a `result` with `is_error: true` and `terminal_reason: "api_error"`,
  but `subtype: "success"`. An expired login fails the same way, though
  `auth status` says signed in until a run has tried. So a reply fails on
  `is_error` and `terminal_reason`, never on `subtype`, and an
  `authentication_failed` asks `auth status` again.
- **Claude Code starts the MCP server again** if it exits mid-session, for
  the next call: a new connection, with `initialize` and then `tools/call`,
  without `tools/list`.
- **The stream's shapes**:
  - `assistant` comes once per content block, with the same `message.id`,
    and partial `usage`. A message's final usage is in its `message_delta`.
  - A tool's result in a `user` event is a list of text blocks, or a string
    when it's an error, whether the server said `isError` or answered with a
    JSON-RPC error.
  - `rate_limit_event` comes once a turn, with `unifiedWindows.five_hour`
    and `seven_day`, each with its `utilization` and when it resets.
  - `result.credential_expires_at` gives the login's expiry on every reply.
- **The MCP handshake**: a `server/discover` probe (answered "method not
  found"), `initialize` (protocol `2025-11-25`), `notifications/initialized`,
  `tools/list`, then `tools/call` with `_meta` holding
  `claudecode/toolUseId` and a `progressToken`.

## How it works

```
 ChatReplyJob
   └─ ClaudeReply (a ChatReply)                    nax
        ├─ spawns: claude -p --input-format stream-json --output-format stream-json …
        │     stdin  ← my message, as one stream-json user message
        │     stdout → events → Message and ToolCall records, broadcast as today
        │     MCP (stdio) → bin/rbbot-mcp-bridge ──unix socket──┐
        │                                                       │
        └─ Rbbot::McpServer, a thread of the reply  ◄───────────┘
              tools/list → Rbbot::Tools.available(context)
              tools/call → Rbbot::Tools.call(name, arguments, context)
                             └─ Rbbot::Context: lint, approve, run on the chat's host, record
```

- **`claude` runs on nax**, where overbee runs, whatever the chat's host.
  The tools reach the chat's host through `Rbbot::Context`, as they do now,
  so nothing changes about where scripts run or how they're recorded.
- **Tools run in the reply's own thread,** through a small bridge that
  `claude` starts as a stdio MCP server, which just passes lines to a Unix
  socket the reply listens on. The tool code, `Rbbot::Context` and
  approvals are what RubyLLM's chats use, and so are connectors' tools,
  once `../ongoing/mcp.md` is built.
- **Claude Code runs the loop.** It calls the model, calls tools, keeps the
  conversation in its session file, and compacts it when it gets long.
  Overbee records what the stream shows, for the page, search, and a later
  switch to another model.

## The pieces

### A Claude server

A `ModelServer` with a new kind, `claude` ("Claude subscription"), on the
Models page beside Ollama and OpenRouter.

- **It's a config directory,** not a URL or key: the `CLAUDE_CONFIG_DIR`
  that `claude` keeps its login, settings and sessions in. That's a new
  column, `config_dir`. `base_url` and `api_key` aren't used (`base_url`'s
  validation skips this kind). Two servers, "Claude (personal)" at
  `~/.config/claude-personal` and "Claude (work)" at
  `~/.config/claude-work`, are the two subscriptions.
- **Adding one** runs `CLAUDE_CONFIG_DIR=<dir> claude auth status --json`.
  Not signed in, and the form says so and shows the command to run in a
  terminal on nax: `CLAUDE_CONFIG_DIR=<dir> claude auth login`. Overbee has
  terminals, so that's a click away. There's no login button in overbee,
  since the sign-in has to go through Anthropic's own flow.
- **Its page** shows the plan (`subscriptionType`), the account's email
  and organization, when the login expires, and the last rate limit
  windows (see Usage limits). A Refresh asks `auth status` again.
- **Its models** are a constant, `ClaudeCli::MODELS`: `claude-opus-5-5`
  and `claude-sonnet-5-5` to start, with names and context lengths, since
  the CLI has no documented way to list them. They're added disabled, as
  any server's are, and enabled on the page. A context length learned from
  a reply's `modelUsage[…].contextWindow` replaces the constant's, as an
  Ollama model's learned length does, since a plan may give a model less
  than the API does.
- **No prices.** The `result`'s `total_cost_usd` is what the API would
  charge, not what I pay. It's kept per reply, to see what the subscription
  saves, but not shown (see Cost).

### Running `claude`

`ClaudeCli`, in `app/models/`, builds the command and starts it.

```
claude -p
  --input-format stream-json --output-format stream-json --verbose
  --include-partial-messages
  --model claude-opus-5-5
  --effort <the chat's>
  --system-prompt <ChatReply#instructions>
  --tools ""
  --mcp-config <json> --strict-mcp-config
  --allowedTools mcp__rbbot__*
  --permission-prompts none
  --setting-sources "" --disable-slash-commands
  [--resume <session id>]
```

- **The system prompt** is the one RubyLLM's chats get, `INSTRUCTIONS`,
  the probe's environment and the skills catalog, so the model's told the
  same things. Claude Code records the prompt on a session's first request
  and sends that record on every later one and every resume, until it
  compacts (`--system-prompt-snapshot`, on by default). That matches the
  chat keeping the probe's environment for its life.
- **Only rbbot's tools.** `--tools ""` takes every built-in tool away,
  Agent, ToolSearch and the rest included. `--strict-mcp-config` ignores
  any MCP server but rbbot's, the account's claude.ai connectors included.
  `--allowedTools mcp__rbbot__*` lets its tools run without Claude Code
  asking, since rbbot does its own approvals, and `--permission-prompts
  none` refuses anything that would ask.
- **The init check.** The stream's `system/init` lists the session's tools
  and where its key came from. If the tools are anything but
  `mcp__rbbot__<name>` for rbbot's tools, or `apiKeySource` isn't `"none"`
  (an API key leaked in, which would bill tokens), the reply is stopped and
  fails, saying which. That keeps a future `claude` that adds a tool, or a
  setting that sneaks one in, from quietly changing what the model can do.
  Every `tool_use` in the stream is checked against the same list too, in
  case a later `claude` adds tools after init, as it does with connectors
  when `--strict-mcp-config` is left off.
- **The environment** is a short list, not overbee's own: `HOME`, `USER`,
  `LANG`, `PATH` (for `claude` and the bridge's `ruby`), `CLAUDE_CONFIG_DIR`,
  `DISABLE_AUTOUPDATER=1`, since nix manages the binary, and what turns off
  context rbbot didn't put there (see What the spikes found):
  `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, `CLAUDE_CODE_DISABLE_ADVISOR_TOOL=1`
  and `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1`. `ANTHROPIC_API_KEY` and the rest of
  overbee's environment (`SECRET_KEY_BASE`, the master key) never reach it.
- **Thinking** is asked for with `--thinking-display summarized`, a flag
  `--help` doesn't list. Without it, thinking blocks come with no text.
- **Effort** is the chat's, picked beside the model, medium unless I change
  it: `low`, `medium`, `high`, `xhigh` or `max`.
- **The MCP server's entry** in `--mcp-config` has `"timeout": 86400000`, a
  day, which raises both of Claude Code's limits on a call (see Approval).
- **The working directory** is a directory per chat, empty, at
  `~/.local/share/overbee/claude/chats/<chat id>`. `claude` shouldn't read
  overbee's checkout, or anything else, since it has no tools to read with
  and nothing should leak into its context. It has to be the same path
  every time, since Claude Code keeps sessions by working directory
  (`<config dir>/projects/<the path, as a slug>/<session>.jsonl`), and
  `--resume` looks there. It's outside the app's directory so a deploy
  can't move it.
- **The binary** is `claude` on `PATH`, or `config.x.claude_path`, at
  whatever version nixpkgs has, as on my other machines: it isn't pinned.
  Each reply records the `claude_code_version` from init in the log, and
  the init check and the fake's argument checks catch a change in flags or
  tools.

### rbbot's tools over MCP

- **`bin/rbbot-mcp-bridge`**: plain Ruby, no Rails, a few dozen lines. It
  connects to the Unix socket named in its argument, then copies stdin's
  lines to the socket and the socket's to stdout, and exits when either
  closes. `--mcp-config` gives it as
  `{"mcpServers":{"rbbot":{"command":"ruby","args":["<bin>","<socket>"]}}}`.
- **The socket** is per reply, in a directory only I can read
  (`$XDG_RUNTIME_DIR/overbee/`, mode 0700), with a random name, removed when
  the reply ends. A process that isn't mine can't connect, and the name
  doesn't outlive the reply.
- **`Rbbot::McpServer`**, in `lib/rbbot/`, speaks MCP's JSON-RPC over the
  socket, in a thread the reply starts before it spawns `claude`. It takes
  one connection at a time, and another after it closes, since Claude Code
  starts the bridge again if it exits mid-session:
  - `initialize`: the protocol version asked for, the `tools` capability,
    and `serverInfo` `rbbot`.
  - `tools/list`: `Rbbot::Tools.available(context)`, each as `name`,
    `description` and `inputSchema` (the tool's `parameters`), which is
    `Tool#to_function` in MCP's shape. The list is fixed at the session's
    start, so `activate_skill`'s enum of skills is the skills then, as it
    is for RubyLLM's chats. A connector's tools are in it when the chat has
    them, named to fit Claude's 64-character limit with the `mcp__rbbot__`
    prefix (see `../ongoing/mcp.md`).
  - `tools/call`: finds the `ToolCall` by `_meta["claudecode/toolUseId"]`
    (see Recording), marks it running, sets `context.tool_call_id`, and
    runs `Rbbot::Tools.call(name, arguments, context)`. The text comes back
    as one `text` content block, with `isError: true` when it starts with
    `Error:`, which is how `Tools.call` reports a bad call.
  - Anything else gets MCP's "method not found", and a notification gets no
    reply.
- **One call at a time.** The server handles requests in order on its
  thread, so parallel calls run one after another. `Rbbot::Context` runs one
  script at a time anyway, and approvals come one at a time (see Approval).

Two other ways were considered:

- **An MCP endpoint in Rails** (`"type": "http"`). That's a Puma thread
  held for every call waiting on approval, possibly for hours, and a token
  per reply in the URL. The bridge holds neither.
- **The Agent SDK's in-process MCP servers** (`"type": "sdk"`), whose
  messages go over the same stdin and stdout as the stream, so no bridge or
  socket. But that's the private protocol between the SDK and the CLI,
  with no docs and free to change. The bridge only uses what's documented:
  stdio MCP servers and stream JSON.

### The reply

`ClaudeReply < ChatReply`, chosen by `ChatReplyJob` when the chat's model
is on a Claude server. It keeps `ChatReply`'s registry (one reply per chat,
`ChatReply.stop`), its drafts and broadcasts, `token_stats`, `finish`,
`fail!` and `interrupt!`, and replaces `reply`, `converse` and `stop`.
`ChatReply`'s RubyLLM methods stay as they are.

A reply:

1. Builds the context (`build_context`, as now) and the instructions.
2. Starts `Rbbot::McpServer` on a new socket.
3. Decides on the session (see Sessions): `--resume` the chat's, or a new
   one, with the chat's history if there is any.
4. Spawns `claude`, writes my message to its stdin as one stream-json user
   message (`{"type":"user","message":{"role":"user","content":…}}`), and
   reads its stdout line by line, recording as it goes (see Recording).
5. At the `result`, closes stdin so `claude` exits, saves `session_id` on
   the chat, and finishes the chat `idle`, or `failed` with the error when
   `is_error` is set or `terminal_reason` isn't `completed`.

One process per reply, rather than one per chat kept alive: nothing's left
running while I'm away, a restart loses nothing but the reply in progress,
and `--resume` takes a second or two.

### Recording

The stream is turned into the records the chat already has, so the page,
the sidebar, search and figures don't need to know which engine replied.

- **`stream_event`**: `message_start` begins a draft `Message`, as
  `ChatReply#stream`'s first chunk does, with `first_token_at` at the first
  delta. `text_delta` adds to its content and `thinking_delta` to its
  thinking, saved and broadcast at most every 0.25s, as now. `message_delta`
  carries the usage at the end.
- **`assistant`**: the API message whole. Its text and thinking finish the
  draft (`finish_message`'s job), and each `tool_use` block becomes a
  pending `ToolCall` with `call_id` the `toolu_…` id, `name` without the
  `mcp__rbbot__` prefix, and `arguments` its `input`. Claude Code may emit
  one `assistant` event per content block of the same API message, so
  they're merged by `message.id`.
- **`user`**: a tool's result, which `Rbbot::McpServer` has saved on its
  `ToolCall` already. If a call has no result by now, because Claude Code
  refused it rather than sending it to MCP (`permission_denials`), its
  result is taken from here, and it's done.
- **Token figures**: `usage`'s `input_tokens`, `cache_read_input_tokens`
  and `cache_creation_input_tokens` are the prompt, and `output_tokens` the
  reply. The rate runs from the first delta to the last, as now. The
  context length is the model's `effective_context_length`, updated from
  `modelUsage[…].contextWindow` at the `result`.
- **Names**: tool calls are saved with rbbot's own names, so a chat that
  moves to an Ollama or OpenRouter model rebuilds for RubyLLM as it does
  now, with no rewriting.
- **Caps**: 3 bad calls in a row, as now, counted in `Rbbot::McpServer`.
  Over it, the reply stops `claude` and fails with the same message. Tool
  rounds aren't capped.

### Sessions

A chat keeps its Claude session in two new columns: `claude_session_id`,
and `claude_model_server_id`, the account it belongs to.

- **The same account**: `--resume <session id>`, with the chat's model as
  `--model`, so switching between Opus and Sonnet mid-chat keeps the session.
- **No session yet, another account, or a session file that's gone**: a new
  session, with the chat's history so far given in the first message, as a
  `<previous_conversation>` block before mine: each message with its role,
  and each tool call as its name, arguments and result, a long result cut
  to its start and end. That's how a chat that began on Ollama, or on the
  other subscription, goes on with Claude.
- **Leaving Claude**: nothing to do. The records are complete, and
  RubyLLM rebuilds from them. The session is kept on the chat in case it
  comes back to the same account.
- **Compaction**: Claude Code's own is switched off (`DISABLE_AUTO_COMPACT`
  and `DISABLE_COMPACT` in `ClaudeCli::REPLY_ENV`), and overbee compacts a
  Claude chat by itself as it does the others (see Auto-compaction in
  `rbbot.md`). The records keep everything either way.

### Approval

The approver blocks, which `Rbbot::Approval` already allows for: "the
approver records what's waiting, broadcasts it, and polls the record until
Run or Reject sets it (`Approval.poll`), or until the chat is stopped."
RubyLLM's pause-and-rerun can't work here, since the call is inside Claude
Code's loop, which waits on the MCP reply.

- **Asking**: `Rbbot::Context#request_approval` calls the reply's approver,
  which sets the `ToolCall` waiting with the question (the same Markdown
  `RubyLlmTool.question` writes), sets the chat `waiting`, broadcasts both,
  and polls the record with `Approval.poll`.
- **Answering**: `Chat#decide!` records Run or Reject as now. For a Claude
  chat whose reply is running, it then sets the chat back to `generating`,
  and doesn't start a job: the reply that's waiting sees the decision and
  goes on. That's a branch in `decide!`, on `ChatReply.running?(id)`.
- **One at a time**: parallel calls come one after another (see rbbot's
  tools over MCP), so their approvals do too, where a RubyLLM chat asks
  about a round's calls together.
- **Waiting a long time**: the server's `timeout` in `--mcp-config` is a
  day, so Claude Code doesn't give up on a call while I'm away.
  (`MCP_TOOL_TIMEOUT` alone doesn't do it: a call that's silent for 30
  minutes is still abandoned.) A reply that's waiting
  holds a thread and a database connection, as a running one does, so
  Active Job's async pool and the database pool each get room for a few
  more (`config/application.rb`, `config/database.yml`).
- **A message instead**: a message sent while a call waits rejects it, as
  now. For a Claude chat, the waiting call is answered with the rejection,
  that reply finishes, and the new message starts the next one.
- **Auto-run**: `Approval::AUTO`, as now.

### Stop and restarts

- **Stop**: `ClaudeReply#stop` stops the context, which kills a running
  script and rejects a waiting approval, then closes `claude`'s stdin and
  sends its process group TERM, then KILL a few seconds later. The draft is
  marked interrupted, as now.
- **Restarts**: a restart kills `claude` with overbee. `Chat.interrupt_unfinished!`
  already interrupts generating chats, and for a Claude chat it interrupts
  a waiting one too, since there's no reply left to answer. The next
  message resumes the session (see Spikes for how Claude Code takes a
  session cut short mid-call).

### Skills typed as `/name`

`ChatReply#activate_typed_skill` records an assistant message with a done
`activate_skill` call, which RubyLLM's chats read as the model's own call.
Claude's session can't be given a call it didn't make, so for a Claude chat
the skill's content (`activate_skill`'s result) goes before my message in
the user message sent to `claude`. The page shows the same done call as now.

### Usage limits

Each `rate_limit_event` is saved on the server (`usage_limits`, JSON, and
`usage_limits_at`): the five-hour and weekly windows' use and when they
reset. The chat's status line adds them for a Claude chat, as
`Session 19% · Week 32%`, turning warning colored past 80%, and the server's
page shows them. A `status` of `rejected` fails the reply with when the
window resets.

## As built

Everything in the plan above is built, but step 5. These are the details,
and where they differ from the plan.

### The server

- **`base_url` is nullable now**, since a Claude server has none; its
  validation skips this kind. `config_dir` is kept as typed, `~` and all,
  and has to start at `/` or `~`. `ClaudeCli.config_path` expands it when
  `claude` is run.
- **The account** is kept in an `account` JSON column: `auth status`'s
  `loggedIn`, `subscriptionType`, `email`, `orgName` and `loginExpiresAt`.
  It's kept signed out too, so the page can say so. Each `result`'s
  `credential_expires_at` updates `loginExpiresAt`.
- **`auth status` exits 1 signed out**, but still answers with its JSON, so
  the answer counts, not the exit code. It's given 15 seconds, in a process
  group of its own, which is killed if it doesn't answer.
- **The login command** is shown with the directory expanded and
  shell-escaped (`CLAUDE_CONFIG_DIR=/home/me/.config/claude-personal claude
  auth login`), since fish wouldn't expand a `~` after the `=`. It says
  which machine to run it on, and links to the dashboard for a terminal.
- **"Add Claude"** is a button of its own beside the other two, opening a
  form that asks for a name and the config directory
  (`ClaudeServerFormComponent`). The other form's kinds leave Claude out. A
  server that isn't signed in isn't saved, and the form comes back with the
  command. Renaming one doesn't ask `claude`; changing its directory does.
- **Its page** is `ClaudeAccountComponent`, in place of the filter box: the
  plan, email, organization and when the login expires, a warning when it
  has, and the usage limits. Refresh asks `auth status` again.
- **Its models** are both at 1,000,000 tokens in `ClaudeCli::MODELS`. A
  length learned from a reply stays over the constant's at a refresh.
- `ModelServer#client` and `LlmModel#endpoint` raise for a Claude server,
  so nothing tries it over HTTP.

### rbbot's tools over MCP

- **The socket's directory** is `$XDG_RUNTIME_DIR/overbee`, or
  `<tmp>/overbee-<uid>` without it. A directory looser than 0700 is
  tightened, and one that's a symlink or not mine, as could be planted in
  `/tmp`, is refused.
- **A connection at a time**, and another once it closes, since Claude Code
  starts the bridge again if it exits mid-session.
- **Each request checks out a database connection** with `with_connection`,
  and gives it back, rather than wrapping itself in Rails' executor. The
  reply's job thread holds the executor, and with it the load interlock,
  for the whole reply. Taking a share of the interlock on the MCP thread
  would, in development, wait behind a pending reload, which waits for the
  reply, which waits on the MCP answer: a deadlock.
- **Calls go to a handler** given to the server (`call:`), which is
  `ClaudeReply#call_tool`; on its own the server calls `Tools.call`. A
  handler that raises is an `Error:` the model reads, not the end of the
  server. `ping` is answered, and `initialize` gives back the protocol
  version asked for. `Rbbot::Tool#to_mcp` is a tool in `tools/list`'s shape.

### The reply

- **The bad-call cap is counted where it's seen**, in the MCP handler,
  from what the tool returned.
- **Claude Code's own error**, such as "Not logged in", comes as an
  `assistant` event with `error`. It becomes the chat's error, not a
  message. An `authentication_failed` refreshes the server, and the error
  ends with the login command.
- **The init check** also fails when one of rbbot's tools is missing. Init's
  `claude_code_version` is logged.
- **A message is finished at `message_stop`**, as well as at the next
  `message_start` and the `result`. Text after a tool call starts a new
  paragraph.
- **The rate is timed from `message_start`**, the API stream's first event,
  rather than the first text. Claude Code passes a short message's text on
  in a burst, which would make the rate a nonsense.
- **The two threads share only ids.** The reader saves each `tool_use` as a
  pending `ToolCall`, and registers its id under the `toolu_…` id. The MCP
  thread's `tools/call` waits on a `ConditionVariable`, up to 10 seconds,
  for its `tool_use` to be read, since Claude Code may send it before the
  reader gets there. One never read is answered with an error and not run.
  Each thread looks its records up for itself.
- **A result Claude Code gave itself**, for a call it refused, cut short
  ("Connection closed") or gave up waiting on, is taken from the `user`
  event: done if the call never ran, stopped if it did.
- **The system prompt is passed in argv**, with `--system-prompt`. Linux
  limits one argument to 128 KB. `--system-prompt-file` exists if the
  prompt ever gets near that.
- **`claude` runs in a process group of its own**, with only the
  environment `ClaudeCli.reply_env` gives it. Its stdin is closed as soon
  as my message is written, and it exits at the turn's end. A signal is
  TERM to the group, and KILL 3 seconds later.

### Approval, Stop and restarts

- **The approver gives its database connection back** while it waits, and
  each poll (every half second) checks one out for its query. That's
  `ClaudeReply#ask_approval`, on the MCP thread, inside the call's
  `tools/call`. `Chat#await_approval!` sets the chat waiting, and
  `#answered!` back to generating once nothing else waits.
- **`decide!` branches on `ChatReply.awaits_decisions?(id)`**, not
  `running?`: true only for a running reply that waits in its thread.
- **Message's and Script's search-index callbacks use `with_connection`.**
  They used `connection`, which leased a connection to the thread for good,
  so a reply's threads held one each for as long as they lived, a reply
  waiting on me for hours included.
- **The pools**: Active Job's async pool is `RAILS_MAX_THREADS + 5`, since a
  waiting Claude reply keeps its job thread. The database pool is
  `RAILS_MAX_THREADS * 4 + 20`: Puma's threads, five for Action Cable's
  workers, and three for each job thread, since a reply has up to three
  threads that query (its own, a Claude reply's MCP server's, and the one a
  script's output is rendered on). Each gives its connection back after a
  query, so the pool is room for every thread at once, not connections
  held.
- **A message instead**: `Chat#ask!` closes the waiting call with "I sent a
  message instead of answering." and starts a job, which waits while the
  old reply is still registered. The old reply's poll sees the call
  closed and answers the MCP call with the rejection. It stops `claude` as
  soon as that result is in the stream, and so in the session, before the
  model can go on, and ends quietly, leaving the chat's status alone. Its
  `stop` says no, so Stop goes to the next reply, which resumes the
  session.
- **Stop only signals**, since stdin was closed after my message. A waiting
  call is answered "Stopped".
- **Restarts**: waiting Claude chats are interrupted ("overbee restarted
  before it was answered."), and waiting RubyLLM chats stay waiting, since
  their reply is run again once I answer. `claude` has its own process
  group, so a signal to overbee's doesn't reach it. Under systemd it goes
  with the service's cgroup (`KillMode`); anywhere else it dies on its
  broken pipes the next time it, or its bridge, writes.

### Sessions

- **A third column, `claude_session_message_id`**: the last message the
  session has seen, my message, the skill it activated, or the reply's last.
  A session is resumed only with all three columns set and the same server.
  Deleting the server nullifies it, so the chat starts a new session.
- **It's saved at init, as each message starts, and at the end**, so a
  restart mid-reply doesn't lose the session or what it has seen.
- **A resumed session gets what it missed**: the messages after
  `claude_session_message_id` and before mine, as `<conversation_since>`,
  after a line saying it's from another model.
- **A resume that fails** with "No conversation found" (a `result` with no
  init), though the file check found the file, falls back to a new session
  with the chat's history, and is logged.
- **The session file** is
  `<config dir>/projects/<slug>/<session id>.jsonl`. The slug is Claude
  Code 2.1's rule, read from its code: every character but a letter or
  digit becomes `-`, and a slug longer than 200 is cut there, with `-` and
  a hash of the path (JavaScript's string hash, in base 36) after it. The
  working directory's symlinks are resolved first, as the system gives
  `claude` its directory.
- **The blocks** (`ClaudeHistory`): a lead sentence, then each message as
  `<message role="…">` (with `interrupted="true"` when it was), and each
  tool call as `<tool_call name="…">` holding `<arguments>` (JSON) and
  `<result>`. Long arguments or results keep 2,000 characters at each end,
  saying how many were cut. Thinking is left out, as RubyLLM leaves it out.

### `/name`

The skill's `<skill_content>` goes in my message, after `I activated the
<name> skill for this message, which gave:`, so the model doesn't activate
it again. The order is what the session missed, then the skill, then my
message.

### Usage limits

- **Stored** in `usage_limits` as `status` (`allowed`, `allowed_warning` or
  `rejected`), `window` (the one the status is of), `resets_at`, and
  `windows`, each of `unifiedWindows` by name as `used` (0 to 1),
  `resets_at` and `status`, with times as ISO 8601. `usage_limits_at` is
  when.
- **The status line** shows `Session N% · Week N%` (`five_hour` and
  `seven_day`), each warning colored past 80%, with when it resets in its
  tooltip.
- **The server's page** shows each window as a progress bar, with when it
  resets, updated live as replies report them.
- **`rejected`** stops `claude` and fails the reply, saying which window and
  when it resets, in local time: "Claude's five-hour limit has been
  reached. It resets at 3:40 PM, in about 2 hours: send a message then to
  go on."

### Effort

- **`chats.effort`**, a string, `medium` unless I pick another, from
  `ClaudeCli::EFFORTS` (`low`, `medium`, `high`, `xhigh`, `max`, what
  `--effort` takes). `claude` only warns of a value it doesn't know, and
  goes on with its default, so a chat can't keep one that isn't in the list.
- **It's given on every run** as `--effort`, a resume included, so changing
  it mid-chat changes the next reply.
- **The picker** is a select beside the model, on a new chat and a chat's
  page, shown only while the model picked is a Claude one: a Claude model's
  option is marked `data-claude` (`LlmModel.picker_options`), and a small
  Stimulus controller (`effort`) hides the select for the others. Other
  models don't use it.

### Cost

- **`messages.api_cost_usd`**, on a reply's last message: what the reply
  would have cost on the API, in US dollars. It isn't shown anywhere yet;
  it's there for what the subscription saves.
- **`total_cost_usd` is the session's so far**, across resumes and models,
  as `modelUsage` is (the resume fixture's is the sum of both runs'). So
  the chat keeps its session's in `claude_session_cost_usd`, and a reply's
  cost is what that grew by. A new session starts it again.
- **A run that never reaches its `result`**, killed or superseded, leaves
  its cost to the next reply's. A `result` that never asked the model, such
  as signed out, says 0, which is left out.

### Tried by hand

On frix, with the real `claude`, the personal login, Sonnet, and Opus once:

- A tool call on auto-run.
- Approval, with one call run and one rejected.
- A session resumed from Sonnet to Opus, which remembered an earlier
  message.
- The usage windows, recorded and shown.
- `--effort` at `medium` and `max` on Sonnet in print mode, and a bad value,
  which `claude` warns of and ignores.

### On nax

Checked on 2027-01-01. `claude` is in nax's packages, and both servers are
on the Models page: the personal one, in `~/.config/claude-personal`, and the
work one, in `~/.config/claude-unabridged` (`claude-work` in the steps
below). Chats have run on each: over 11,000 replies since 2026-11-20, nearly
all on the work account.

Not recorded anywhere: step 5's check that restarting overbee while a Claude
chat waits on me leaves no `claude` behind.

## Changes, by file

| Where | What |
| - | - |
| `db/migrate/…_add_claude_to_model_servers.rb` | `model_servers.config_dir`, `account`, `usage_limits`, `usage_limits_at`; `base_url` nullable |
| `db/migrate/…_add_claude_sessions_to_chats.rb` | `chats.claude_session_id`, `claude_model_server_id` (nullified when the server's deleted), `claude_session_message_id` |
| `db/migrate/…_add_effort_to_chats.rb` | `chats.effort`, `medium` by default |
| `db/migrate/…_add_api_cost_to_messages.rb` | `messages.api_cost_usd`, `chats.claude_session_cost_usd` |
| `app/models/model_server.rb` | The `claude` kind; `config_dir`; sign-in check and Refresh by `ClaudeCli.auth_status`; `account`, `login_command`, `address`; models from `ClaudeCli::MODELS`; `usage_windows`, `note_usage_limits` |
| `app/models/claude_cli.rb` | New: `MODELS`, `EFFORTS`, the command and environment, the MCP config, the chat's directory, the session file's path, `usage_limits`, `start`, `auth_status` |
| `app/models/claude_reply.rb` | New: the reply, recording, the checks, caps, sessions, approval, stop, cost |
| `app/models/claude_history.rb` | New: `<previous_conversation>` and `<conversation_since>` |
| `app/models/chat_reply.rb` | Shared helpers for a subclass (drafts, calls, results, `halt`, `approver`); `stop` says whether it stopped; `awaits_decisions?`; one registry for both kinds |
| `app/jobs/chat_reply_job.rb` | Picks `ClaudeReply` for a Claude model |
| `app/models/chat.rb` | `claude?`, `claude_model_server`, `effort`; `decide!`'s branch, `await_approval!`, `answered!`; `interrupt_unfinished!` for waiting Claude chats |
| `app/models/message.rb`, `app/models/script.rb` | Search-index callbacks with `with_connection` |
| `app/models/llm_model.rb`, `app/models/tool_call.rb` | No `endpoint` for a Claude model; `picker_options`, marking Claude's; `ToolCall#pending?` |
| `lib/rbbot/mcp_server.rb` | New: MCP over the socket, onto a handler or `Rbbot::Tools` |
| `lib/rbbot/tool.rb` | `to_mcp` |
| `lib/rbbot/tools/edit_file.rb`, `execute_ruby.rb` | A rejection's reason ending in a full stop doesn't get a second |
| `bin/rbbot-mcp-bridge` | New: stdio to the socket |
| `app/components/claude_*_component` | New: the Claude server's form, its account and limits, the login command |
| `app/components/llm_model_list_component`, `model_server_list_component.rb`, `model_server_form_component.rb` | Add Claude, and a Claude server's page |
| `app/controllers/model_servers_controller.rb`, `config/locales/en.yml` | `config_dir`, and the server's address in the log |
| `app/views/chats/_status.html.erb` | The usage windows |
| `app/views/chats/_model_select.html.erb`, `_new.html.erb`, `_chat.html.erb`, `app/controllers/chats_controller.rb`, `app/javascript/controllers/effort_controller.js` | The effort, beside the model, for a Claude model |
| `config/application.rb`, `config/database.yml` | Room in the job and database pools for waiting replies |
| `config/environments/test.rb` | The fake `claude`, and the chats' directory under `tmp/` |
| `spec/support/bin/claude`, `spec/support/claude_stubs.rb`, `spec/fixtures/files/claude/` | The fake, its helpers, and the recorded streams |
| `doc/completed/rbbot.md` | Core concept's models, and a Claude part in "As built" |

## Testing

- **A fake `claude`**: `spec/support/bin/claude`, a Ruby script that
  `ClaudeCli` runs in place of the real one (`config.x.claude_path`). It
  checks its arguments and environment, replays a recorded stream from a
  fixture, and where the fixture has a tool call, starts the MCP server
  from `--mcp-config` and calls the tool, as Claude Code would, writing the
  result into the stream. So the specs drive the real bridge, socket and
  `Rbbot::McpServer`. It keeps session files as the real one does, and
  answers `auth status`. A `fake.json` in the config directory picks the
  stream and changes it: more rounds, other arguments, a refused call, an
  extra tool, an API key, an early exit, a hang, an abandoned call, the
  rate limits, a lost session.
- **Fixtures** are streams recorded from real runs, with ids and the
  account scrubbed: a plain answer, thinking, a tool call, two in parallel,
  a bad call, a JSON-RPC error, an error `result`, an expired login, a call
  killed midway, and a resume on another model. `*.mcp.jsonl` beside some
  is the MCP traffic Claude Code sent.
- **Specs**: the recording (messages, tool calls, figures), approval (Run,
  Reject, parallel calls, a message instead, Stop while waiting, Claude
  Code giving up), the caps, the checks (an extra tool at init or later, an
  API key), failing (signed out, an early exit, no `claude`), sessions
  (resume, a new account, a gone file, a lost session, a deleted server,
  `<previous_conversation>` and `<conversation_since>`), switching to and
  from an OpenRouter model, `/name`, usage limits, the bridge, the MCP
  server, `ClaudeCli`, restarts, and the Models page.
- **By hand**, on nax, on both accounts: a chat with Opus and one with
  Sonnet, one that edits a file with approval, one switched from Sonnet to
  an OpenRouter model and back, Stop while a script runs, and the effort
  select showing for a Claude model and not for the others.

## Steps

0. **Spikes**, with the real `claude`, before building on what they decide
   (done: see What the spikes found):
   - A session killed mid-call, then `--resume`d: does Claude Code close the
     call itself, and what does the model see?
   - A tool call held for 30 minutes: does it survive, with
     `MCP_TOOL_TIMEOUT` set?
   - Do parallel calls reach MCP at the same time, or one after another,
     and does Claude Code mind a slow first one?
   - Thinking: does the stream carry `thinking_delta` text, and does it
     need `showThinkingSummaries` in `--settings`?
   - Is anything in the context beyond the system prompt and tools, such as
     auto memory (init lists `memory_paths`) or the environment Claude Code
     adds? `--system-prompt-snapshot`'s record, or asking the model, shows
     what's there. Turn off what shouldn't be.
   - `--resume` with another `--model`.
   - What init or the `result` look like signed out, and with an expired
     login.
1. **The server**: the `claude` kind, `config_dir`, `auth status`, the
   models, the Models page.
2. **Replies on auto-run**: the bridge, `Rbbot::McpServer`, `ClaudeReply`,
   recording, figures, caps, the init check, and the fake `claude`.
3. **Approval, Stop and restarts.**
4. **Sessions and switching**, `/name`, and usage limits.
5. **nax**, by hand:
   - `claude-code` in nax's packages, on the service's `PATH`.
   - `ruby` on the service's `PATH` too, since the bridge runs as `ruby
     bin/rbbot-mcp-bridge`, and `claude` gets overbee's `PATH`.
   - `XDG_RUNTIME_DIR` set for the service, or the sockets go to the
     fallback, `<tmp>/overbee-<uid>`.
   - The two logins, in a terminal on nax:
     `CLAUDE_CONFIG_DIR=$HOME/.config/claude-personal claude auth login`,
     and the same with `claude-work`. (`$HOME`, since fish doesn't expand
     `~` after the `=`.)
   - Both servers added on the Models page with Add Claude, and their
     models enabled.
   - A smoke test on each account: the by-hand list under Testing.
   - The service's `KillMode` takes `claude` down on a restart: restart
     while a Claude chat waits on me, then check `pgrep -a claude` finds
     nothing.

## Claude's connectors, for later

The connectors set up in claude.ai (Atlassian's, on the work account) could
be passed through to Claude instead. Atlassian is now reached with `acli`
(see `../ongoing/mcp.md`), so this matters less. It was tried on the personal account, whose Claude Docs and
Trello connectors work as Atlassian's would:

- **They need `--strict-mcp-config` off,** since it keeps them out. Off, they
  load in the background, usually after `system/init`, and were in the
  model's tools after a call that slept 8 seconds. The first request of a
  reply may go out without them.
- **`--disallowedTools mcp__claude_ai_<Name>`** takes a whole connector out
  of the model's tools. The prefix is `mcp__` and the connector's name
  ("claude.ai Claude Docs") with spaces and dots as underscores.
- **One not in `--allowedTools` is refused** under `--permission-prompts
  none`, and listed in the `result`'s `permission_denials`.
- **`--permission-prompt-tool mcp__rbbot__approve`** hands the question to
  rbbot instead. Claude Code called the MCP server's `approve` tool with
  `{"tool_name", "input", "tool_use_id"}`, the answer
  `{"behavior":"deny","message":"…"}` reached the model as the call's error,
  and `approve` wasn't among the model's own tools.
- `claude mcp list` lists the account's connectors and their status, but no
  tools, so a policy would be per connector.

Doing it would mean: connectors listed per Claude server with a policy each
(Off in `--disallowedTools`, Allow in `--allowedTools`, Ask through
`approve`), every `tool_use` checked against rbbot's tools and the chosen
connectors' prefixes in place of the init check, connector calls recorded
from the stream alone, written as text for other models, and a way to wait
for the connectors before my message goes in.

## Decided

The questions the build left open, and what I decided:

- **Effort**: medium by default, picked per chat beside the model (see
  Effort, under As built). Not part of the model's configuration, as an
  OpenRouter model's providers are.
- **The API-equivalent cost**: kept per reply, so what the subscription
  saves can be answered later, but not shown anywhere yet (see Cost).
- **Asking one at a time**: parallel calls are approved one after another,
  which is fine for now. If it gets tedious, the server could hold the
  first call until the `assistant` event's other `tool_use` blocks have
  arrived, and ask about them all at once.
- **Claude Code's version**: follow nixpkgs, unpinned, so it stays in step
  with what my other machines have.
- **Where `claude` runs**: always nax. If a chat's host ever needs its own
  `claude`, the bridge's socket would have to become TCP over the tailnet,
  and the tools would still run through overbee.
- **The work account**: my employer allows it for personal use, so it can
  be used for anything. The personal account is a safety valve, and keeps a
  few things apart.
- **The context Claude Code adds** that nothing turns off (the line before
  the prompt, the environment block, the model's name, the date, and a
  reminder with the account's email): lived with, unless the model behaves
  oddly because of it.
- **Deferred tools**, which init's list doesn't show (the placeholder, and
  `advisor`, which its variable turns off): left until one's a problem. If
  one is, the session file records the tools sent with the first request,
  which a check could read.
- **The system prompt as an argument**: kept. Linux limits one to 128 KB,
  and a prompt that big would mean something's gone badly wrong;
  `--system-prompt-file` is the way out if it ever comes to that.
