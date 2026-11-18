# Claude too

rbbot with Claude's models, Opus and Sonnet, on my own subscriptions: the
personal Pro plan, and the work Team plan. The model gets rbbot's tools and
nothing else, and works the way rbbot's other models do. Connectors, such
as Atlassian's for Jira, come as rbbot tools (see `mcp_connectors.md`), so
Claude gets them the same way.

Status: being built, on branch `claude-too`.

## Progress

Decided before starting: the spikes and fixtures use the personal login
with Sonnet; no `--effort` and no API-equivalent cost yet (both stay open
questions); step 5, on nax, is mine to do by hand.

- [x] 0. Spikes, and fixtures recorded from real runs
- [x] 1. The server: the `claude` kind, `config_dir`, `auth status`, models, the Models page
- [x] 2a. `bin/rbbot-mcp-bridge` and `Rbbot::McpServer`
- [x] 2b. `ClaudeCli`, `ClaudeReply` on auto-run, recording, figures, caps, the init check, the fake `claude`
- [x] 3. Approval, Stop and restarts
- [ ] 4. Sessions and switching, `/name`, usage limits
- [ ] Docs: this plan's findings, and `doc/rbbot.md`'s "As built"
- [ ] 5. nax (by hand): `claude-code` in its packages, the two logins, a smoke test on each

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
projects is my employer's question, not Anthropic's.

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
  once `mcp_connectors.md` is built.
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
  charge, not what I pay, so it's ignored for now (see Open questions).

### Running `claude`

`ClaudeCli`, in `app/models/`, builds the command and starts it.

```
claude -p
  --input-format stream-json --output-format stream-json --verbose
  --include-partial-messages
  --model claude-opus-5-5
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
- **The binary** is `claude` on `PATH`, or `config.x.claude_path`. Each
  reply records the `claude_code_version` from init in the log.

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
    prefix (see `mcp_connectors.md`).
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
- **Caps**: 25 rounds and 3 bad calls in a row, as now, counted in
  `Rbbot::McpServer`. Over either, the reply stops `claude` and fails with
  the same messages.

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
- **Compaction**: Claude Code compacts a long session by itself, so a
  Claude chat doesn't fail when it outgrows its context, which "Trimming"
  under Later in `rbbot.md` still means for the others. The records keep
  everything either way.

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

## Changes, by file

| Where | What |
| - | - |
| `db/migrate/` | `model_servers.config_dir`, `usage_limits`, `usage_limits_at`; `chats.claude_session_id`, `claude_model_server_id` |
| `app/models/model_server.rb` | The `claude` kind; validation by `ClaudeCli.auth_status`; models from `ClaudeCli::MODELS` |
| `app/models/claude_cli.rb` | New: the command, environment, working directory, spawning, `auth_status`, `MODELS` |
| `app/models/claude_reply.rb` | New: the reply, recording, sessions, approval, stop |
| `app/models/chat_reply.rb` | `instructions` and the shared helpers made available to a subclass |
| `app/jobs/chat_reply_job.rb` | Picks `ClaudeReply` for a Claude model |
| `app/models/chat.rb` | `decide!`'s branch; `interrupt_unfinished!` for waiting Claude chats |
| `lib/rbbot/mcp_server.rb` | New: MCP over the socket, onto `Rbbot::Tools` |
| `bin/rbbot-mcp-bridge` | New: stdio to the socket |
| `app/views/model_servers/`, `app/components/` | The Claude server's form and page; the status line's limits |
| `config/application.rb`, `config/database.yml` | Room in the job and database pools for waiting replies |
| `doc/rbbot.md` | Core concept's models, and an "As built" section once built |

## Testing

- **A fake `claude`**: `spec/support/bin/claude`, a Ruby script that
  `ClaudeCli` runs in place of the real one (`config.x.claude_path`). It
  checks its arguments, replays a recorded stream from a fixture, and where
  the fixture has a tool call, starts the MCP server from `--mcp-config` and
  calls the tool, as Claude Code would, writing the result into the stream.
  So the specs drive the real bridge, socket and `Rbbot::McpServer`.
- **Fixtures** are streams recorded from real runs, with ids and the
  account scrubbed: a plain answer, a tool call, two in parallel, a bad
  call, an error `result`, and a `rate_limit_event`.
- **Specs**: the recording (messages, tool calls, figures), approval (Run,
  Reject, a message instead, Stop while waiting), the caps, the checks (an
  extra tool at init or later, an API key), sessions (resume, a new
  account, a `<previous_conversation>`), switching to and from an
  OpenRouter model, and `/name`.
- **By hand**, on nax, on both accounts: a chat with Opus and one with
  Sonnet, one that edits a file with approval, one switched from Sonnet to
  an OpenRouter model and back, and Stop while a script runs.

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
5. **nax**: `claude-code` in its packages, the two logins, a smoke test on
   each, and `doc/rbbot.md` brought up to date.

## Claude's connectors, for later

The connectors set up in claude.ai (Atlassian's, on the work account) could
be passed through to Claude instead, if `mcp_connectors.md` can't reach
Atlassian. It was tried on the personal account, whose Claude Docs and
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

## Open questions

- **Effort.** `--effort` takes low to max, and Claude Code's default isn't
  the API's. Configure a Claude model with an effort, more than once as an
  OpenRouter model is with providers ("Opus 5.5 · high"), or pick it per
  chat beside the model?
- **The API-equivalent cost** in each `result` is what the reply would
  have cost on the API. Worth keeping per message, to see what the
  subscription saves, and for the running cost per chat under Later?
- **Asking one at a time.** Parallel calls are approved one after another.
  If that's tedious, the server could take a round's calls together, by
  holding the first until the `assistant` event's other `tool_use` blocks
  have arrived, and ask about them all at once.
- **Claude Code's version** is whatever nixpkgs has. The init check and the
  fake's argument checks catch a change in flags or tools. Pin it, or
  follow nixpkgs?
- **Where `claude` runs**: always nax. If a chat's host ever needs its own
  `claude`, the bridge's socket would have to become TCP over the tailnet,
  and the tools would still run through overbee.
- **The work account** on a personal project is my employer's call. The
  plan only makes it possible.
