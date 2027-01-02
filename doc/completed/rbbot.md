# rbbot

A chat bot in overbee, with chats kept per project, whose model works mostly
by writing Ruby. The harness gives the model only a few tools, and the
main one runs a Ruby script. Forcing the work into readable, linted Ruby makes
everything the model does easy to read and audit, both while it happens and
later.

Status: complete. Built, and in daily use on nax. This is also the reference
for how rbbot works, kept up to date as it changes. The plan comes first, then "As
built", with the details and where they differ, then what's left for later
and the open questions.

## Core concept

- **Models**: Ollama (local, and remote on the tailnet, like frix's) and
  OpenRouter at first. In production, nax uses frix's Ollama models, the
  DeepSeek v4 that DwarfStar serves on frix, and any OpenRouter model.
  Since then, a Claude subscription is a kind of server too, whose Opus and
  Sonnet are reached through Claude Code's `claude` rather than an API (see
  [claude_too.md](claude_too.md)).
- **The main tool, `execute_ruby`**: the model sends a script. The harness
  checks its syntax, which is the only thing that stops a script, and runs
  standardrb over it. The script runs as written, and the model gets its
  output, with the linter's warnings to learn from.
- **Style**: the tool's instructions ask for simple imperative scripts, with
  methods once a script gets long and classes or structs where they fit.
  Readability over brevity.
- **Script search**: every script a model has written is kept and can be
  searched, by me in the GUI and maybe by models through a tool.
- **Environment**: the model can learn its hostname, OS, working directory and
  so on. The basics go in the system prompt, and anything else is a script
  away.
- **Skills**: discovered automatically from `~/.agents/skills` and, for
  skills meant only for rbbot, `lib/rbbot/skills/` and
  `~/.config/overbee/skills`, on the server, and from a project's
  `.agents/skills`, `.overbee/skills` and `.rbbot/skills`, in the Agent
  Skills format, and loaded on demand.
- **Tool extensions**: more tools can be added as Ruby files in
  `lib/rbbot/tools/`, found automatically.
- **Ruby extensions**: Ruby files in `lib/rbbot/ext/`, loaded before every
  script the model runs, add gems and helpers to scripts, and lines to
  `execute_ruby`'s description saying so. How to add either is in
  [rbbot_extending.md](rbbot_extending.md).

## Decisions

- RubyLLM as the client, with a hand-written client as the fallback.
- Plain standard, plus Metrics cops as advice that doesn't reject a script.
- Approval of each script is the default, switchable to auto-run per chat.
- Tools: `execute_ruby`, `read_file`, `edit_file`, `search_history` and
  `activate_skill`, plus any extensions.
- Chats are their own page in overbee, opened apart from the terminal and
  editor, and start in a project's directory on its host (see Interface).
- Every project used with rbbot is trusted, so project skills load.
- Skills other than a project's are the server's, not the chat host's, so
  one machine, the one running overbee, is where they're installed.
- `.claude/skills/` isn't scanned. Skills that matter are already in
  `~/.agents/skills`, and symlinked into Claude's directory from there.
- Skills and tools live in overbee's repo. There are no user-level tool
  extensions, since overbee has one user.
- Model servers are added on a Models page, and their models are disabled
  until enabled there. A searchable OpenRouter browser comes later.

## Interface

Overbee moves from sessions to projects. The root page lists each machine's
projects instead of its tmux sessions, and a project has a page of its own,
which is rbbot's home: its chats, and buttons to its terminal and editor.

### Projects

Today a project is a `Project` read from `tproj --list --json`, and a session
is whatever tmux has. Both stay, and a project becomes the thing the UI is
built around:

- **A project is a host and a directory.** tproj names it (`key`) and knows
  its session. A tmux session that matches no tproj project (one made with
  New session, say) is a project too, named after its session, with the
  session's directory.
- **Sessions and projects are 1:1.** A project's session is the one tproj
  names for it, or else the session whose start directory is the project's.
  If two sessions ever share a directory, which shouldn't happen, each is
  shown as a project of its own.
- **Active** means it has a tmux session.
- A new Active Record model records each project overbee has touched: host,
  directory, key, and `accessed_at`. Its chats belong to it. Opening the
  project page, its terminal, its editor, or sending a chat message counts as
  an access. The tproj class is renamed (`TprojProject`, say) so the record
  can be `Project`.

### Dashboard (root)

Each machine's card lists:

1. Every active project, however many there are.
2. If that's fewer than 5, then the most recently accessed inactive projects
   on that machine, by `accessed_at`,
3. and then random launchable tproj projects, until there are 5.

The random ones are shuffled with a seed of the machine and the day, so the
list doesn't reshuffle each time the card refreshes (the frame polls and
morphs).

An active project's row shows what a session row does today: its windows,
attached clients, last activity and agent states. An inactive one shows when
it was last accessed, or that it hasn't been.

The collapsed card below holds every inactive project not already listed.
Its buttons go to the project page, as rows do, rather than launching.

Clicking a row, or View in its ⋮ menu, opens the project page. The menu is:

- **View**: the project page.
- **Terminal**: the project's session's terminal, which is what clicking a
  row does today. On an inactive project it launches the tproj project first,
  as a project button does today.
- **Editor**: the project's directory in the editor.
- **Kill**: kills the session, on an active project only.

The machine's menu keeps New session.

### Project page

```
┌───────────────────────────────────────────────────────────┐
│ [rbbot logo] rbbot                                   (CZ) │  navbar
├──────────────┬────────────────────────────────────────────┤
│ [search    ] │ overbee @nax        [Terminal] [Editor]    │
│              ├────────────────────────────────────────────┤
│ Active chats │                                            │
│ ▸ Lint pipe… │   chat history, or a new chat              │
│ ▸ Fix the …  │                                            │
│ ▸ …          │                                            │
│              │                                            │
│ [Archive]    │ ┌────────────────────────────────────────┐ │
│              │ │ message…                         [Send]│ │
│ [«]          │ └────────────────────────────────────────┘ │
│              │ [model ▾] [Auto] [Tools]   41 tok/s · 12k/128k │
└──────────────┴────────────────────────────────────────────┘
```

- **The navbar** shows the rbbot logo (`app/assets/images/rbbot.svg`) where
  the bee is, and reads "rbbot". `AppHeaderComponent` takes the logo and
  title, with the bee and "Overbee" as defaults. Both still link to the root.
- **The header** has the project's name, `@host` when there are several
  machines (as the terminal's header does), and buttons to its Terminal and
  Editor, which work as the dashboard menu's do.
- **The sidebar**, on the left, has, top to bottom:
  - **Search** over chat histories, this project's, archived ones included.
    Results show the chat and a snippet, and open the chat at that message.
    It's the index `search_history` uses (`HistorySearch`), over messages,
    scripts and their output, and other tool calls.
  - **Active chats**, most recently active first, each titled by its first
    message, cut short. A chat waiting on an approval, or still generating,
    is marked, as the dashboard marks agent states.
  - **Archive**, a button that lists archived chats in the sidebar's place,
    with a way back. An archived chat opens read-only, and can be unarchived.
  - The sidebar can be hidden with a button, and is hidden by default below
    the `lg` breakpoint, where it opens over the chat instead (daisyUI's
    `drawer` with `lg:drawer-open`). Whether it's hidden is kept per browser.
- **The main area** is a new chat by default, or the chosen chat's history.
  The chosen chat is in the URL
  (`hosts/:host_name/projects/:key/chats/:id`), so it can be linked and
  reloaded.
- A chat stays active until it's archived, from a menu on the chat.

### Chat

In the style of ChatGPT and Open WebUI: history above, input at the bottom.

- **Messages**: mine in bubbles on the right (daisyUI `chat chat-end`),
  the model's on the left, full width and unboxed, rendered as Markdown. The
  two are never mistaken for each other.
- **Tool calls** sit in the model's turn, where they happened, as collapsed
  blocks: the tool and a one-line summary (for `execute_ruby`, the script's
  first line, and its exit status and duration). Opened, a block shows the
  highlighted script, any lint warnings, and the output.
  `edit_file` shows its diff.
- **Approval**: a call waiting for approval is open, with Run and Reject
  buttons (Reject takes an optional reason, which goes to the model). It
  stays visible even when tool calls are hidden.
- **Input**: a textarea that grows, Enter to send and Shift+Enter for a new
  line (on a phone, a Send button). While the model works, Send becomes Stop,
  which stops the stream or kills the running script.
- **Near the input**:
  - **Model**, a picker of the enabled models (see Models), grouped by
    server, chosen per chat, and changeable mid-chat. A new chat takes the
    last one used.
  - **Auto**, a toggle for auto-run, kept on the chat.
  - **Tools**, a toggle to show or hide tool calls, kept per user, as the
    theme is.
  - **Token rate and context**, hidden until the chat has a message (see
    below).

### Token rate and context

- **Rate**: tokens per second of the model's output, from the first streamed
  token to the last, so the time to process the prompt doesn't count. It's
  the last reply's rate, with the average over the chat in its tooltip.
  Output tokens come from the response's `usage` where the provider gives it
  (OpenRouter, Ollama), and otherwise from counting streamed chunks. Ollama's
  native API reports `eval_count` and `eval_duration`, which are exact, if
  the client ends up using it.
- **Context**: the last request's prompt tokens plus its reply's tokens,
  against the model's context length, as `12k / 128k`. The length comes from
  OpenRouter's model list (`context_length`), or for Ollama from the server's
  configured length (`/api/ps` for a loaded model, `OLLAMA_CONTEXT_LENGTH`),
  not the model's maximum from `/api/show`, since Ollama won't use more than
  it's configured for. A provider's settings can override it. The figure
  turns warning colored past 80%.

Both are saved on each assistant message, so they show again on reload.

### Streaming

Overbee didn't load Action Cable or Active Job before rbbot (both were
commented out in `config/application.rb`). Turbo Streams over Action Cable is
the simplest way to stream replies:

- Load Action Cable with the `async` adapter. Overbee runs one Puma process,
  so the in-process adapter is enough, with no Redis or Solid Cable.
  `ApplicationCable::Connection` takes the user from the session cookie, as
  controllers do, and checks the origin with `Overbee.same_origin?` in place
  of Action Cable's own check, which a proxy's host and protocol would fool.
- The page subscribes to its chat with `turbo_stream_from`, and the model's
  reply is broadcast as it arrives, the whole message re-rendered and
  replaced, throttled to a few times a second, so Markdown is never half
  parsed in the browser.
- A reply is generated in a thread of its own, not the request, so closing
  the tab doesn't stop it, and opening the chat again picks it up. Active Job
  with its `async` adapter is that thread pool. A restart loses a reply in
  progress, so on boot, unfinished replies are marked interrupted.
- The sidebar's and dashboard's markers (generating, waiting) come from the
  same broadcasts.

### Links between the terminal, editor and rbbot

- **Terminal**: its menu sheet gets **Editor** and **rbbot** buttons, with
  the editor's code icon (from the session row's menu) and the rbbot logo.
  They go to the session's project's editor and project page.
- **Editor**: an rbbot button to the left of the Terminal button in the
  title bar, going to the project page, and an `Overbee: Open the Project's
  rbbot` command to match. The title bar buttons are codicons, and there's no
  rbbot codicon, so this one's an inline copy of the logo, in a simpler,
  one-color version, since its detail blurs at 16 pixels.
  The editor's page needs to know the project, as it knows the session's
  terminal today, so it's opened per project
  (`hosts/:host_name/projects/:key/editor`) rather than per session.
- The editor's back arrow still goes to the root.

### Models

The account menu gets a **Models** link, to a page (`/models`) where model
servers are added and their models picked for the chat's model picker.

```
┌──────────────────────────┬────────────────────────────────┐
│ Servers                  │ frix ollama        [Refresh]   │
│ ▸ frix ollama     3 / 12 │ [filter      ]                 │
│   DwarfStar       1 / 1  │ [x] qwen3-coder:30b    256k    │
│   OpenRouter     2 / 340 │ [ ] llama3.3:70b       128k    │
│                          │ [x] gpt-oss:120b       128k    │
│ [Add server]             │ ...                            │
└──────────────────────────┴────────────────────────────────┘
```

- **A server** is a name, the base URL of an OpenAI-compatible API (frix's
  Ollama at `http://frix:11434/v1`, DwarfStar, OpenRouter), and an optional
  API key. The key is kept with Active Record encryption (`encrypts
  :api_key`), and is never shown again once saved.
- **Adding one** fetches its models from `GET /models`, which every
  OpenAI-compatible server has. A server that can't be reached, or rejects
  the key, isn't saved, and the form says why.
- **The left column** lists the servers, each with how many of its models are
  enabled, out of how many it has. Choosing one shows its models on the
  right. A server can be edited (name, URL, key) or deleted.
- **The right column** lists the chosen server's models, each with a toggle
  that decides whether it's in the model picker, and its context length where
  known. A filter box narrows the list by name.
- **New models are disabled.** All of a new server's models start off, and so
  do models that appear when a server's list is refreshed.
- **Refresh** fetches the list again. A model the server no longer has is
  marked missing and taken out of the picker, but kept, since chats refer to
  it.
- **Context length**: OpenRouter's list gives it. Ollama's OpenAI-compatible
  list doesn't, so for an Ollama server it's read from its native API (see
  Token rate and context). Otherwise it's unknown until set by hand on the
  model.

Deleting a server, or disabling a model, doesn't touch its chats. A chat whose
model is gone keeps its history, and needs another model picked to go on.

### OpenRouter

OpenRouter has hundreds of models, each from several providers, which a
toggle list can't handle well, so it has a flow of its own. The left column
has two buttons: **Add Ollama/OpenAI** (the form above) and **Add
OpenRouter**, which asks only for the API key, with the URL filled in as
`https://openrouter.ai/api/v1` (editable). The key is checked against its
`/key` endpoint, the server's named OpenRouter (or OpenRouter 2, and so on),
and its catalog is fetched in the background.

```
┌────────────────────┬──────────────────────────────────────────────────────┐
│ Servers            │ OpenRouter                       [Refresh] [✎] [🗑] │
│ ▸ OpenRouter     2 │ 469 models from 85 providers, fetched 2 minutes ago  │
│   frix       3 / 8 │ Configured models                                    │
│                    │  DeepSeek V4.1 Flash  DeepInfra Together  1M $1.2 ✕ │
│ [Add Ollama/OpenAI]│  DeepSeek V4.1 Flash  Together            1M $1.2 ✕ │
│ [Add OpenRouter]   │ Allowed providers       │ Allowed models             │
│                    │ [name][country][retain] │ [x] tools only             │
│                    │ [x] DeepInfra  US       │ [name][context][order]     │
│                    │ [ ] Together   US       │ [ ] Qwen3 32B   40k $0.28  │
│                    │ ...                     │ ...                        │
│                    │ 1 model, pinned to DeepInfra…                 [Add]  │
└────────────────────┴──────────────────────────────────────────────────────┘
```

- **The catalog** comes from OpenRouter's documented API, none of which
  needs a key: `GET /providers` (names, slugs, headquarters), `GET /models`
  (prices, context lengths, `supported_parameters`), `GET
  /models/:id/endpoints` per model (each provider's price, context length,
  quantization and tool support) and `GET /endpoints/zdr` (the endpoints
  that keep no data). The endpoints take a request per model, about 470,
  asked eight at a time (about 6 seconds), so the catalog is kept in the
  database per server and refreshed by a `ModelCatalogJob`, with its
  progress shown and the page reloaded when it's done.
- **A provider's endpoints for a model are taken together**: its slug in
  `only` may use any of them (quantizations, regions), so the shortest
  context, the highest price, and those that take tools when any do. A
  service tier's endpoints (priority, flex) are left out, since the slug
  alone doesn't use them.
- **Allowed Providers** lists the providers that offer any model, filtered by
  headquarters, data retention (any, or zero: only endpoints that keep no
  data) and name. Those chosen stay listed whatever the filters, and **All
  shown** chooses every one the filters show. None chosen allows any.
- **Allowed Models** lists the models that take tools (a checkbox shows the
  rest), filtered by name and minimum context length, and ordered by name or
  output price. Choosing providers narrows it at once to the models at least
  one of them offers (with tools), and its context and price become theirs:
  the longest context, and the range of their prices, ordered by the lowest.
  The longest, as OpenRouter's own context for a model is, since it routes a
  request only to the endpoints it fits: one 256k endpoint among 1M ones
  doesn't make the model 256k.
  The page fetches the catalog as JSON and filters it in a Stimulus
  controller, so choices survive the filters.
- **Add** configures each chosen model, enabled, with those of the chosen
  providers that offer it pinned, skipping one configured that way already,
  then clears the choices. With zero retention chosen, only endpoints that
  keep no data count, and the model asks for them (`zdr: true`).
- **Configured models** are listed above, each with its pinned providers,
  context length and output price, and a button to remove it. The same model
  can be configured more than once, with different providers. In the picker
  it's its name and providers: "DeepSeek V4.1 Flash · DeepInfra, Together".
- **Requests** for a pinned model carry OpenRouter's provider routing:
  `provider: { only: [slugs], allow_fallbacks: false }`, and `zdr: true` for
  zero retention. A provider outside `only` gets a 404, "No allowed providers
  are available for the selected model".

Prices shown there are also worth keeping on each message, beside its token
counts, for a running cost per chat.

## Tools

| Tool | Does |
| - | - |
| `execute_ruby` | Lints, then runs a script (see the pipeline below) |
| `read_file` | Returns a file's lines, numbered, with an optional range, or an image for the model to look at |
| `edit_file` | Replaces an exact string, which must occur once, or creates a file |
| `search_history` | Full-text search over this project's chats (messages, thinking, scripts and their output, tool calls), or others' when asked; reads an entry whole, or a chat a page at a time |
| `activate_skill` | Loads a skill's instructions (see Skills) |
| `list_attachments` | Lists the project's attachments, newest first, with the Markdown that shows each |
| `read_attachment` | Reads an attachment's text, or its image for the model to look at, or copies it onto the host (`save_to`) |
| `upload_attachment` | Uploads a file from the host to the project's attachments |
| `share_attachment` | Shares an attachment publicly, or stops, giving its links at the public URL Settings sets, and the Markdown that shows it in a GitHub PR |
| `wait` | Ends the model's turn, and wakes it with a message once some minutes have passed, or once a condition it gave is true |
| `web_search` | Searches the web with SearXNG or Brave, as Settings sets up, and is only offered when one is |
| `spawn_agent` | Starts an agent: a child chat in the project, nested under this one, on a model and effort it picks, or its own; its report wakes the model when it's done |
| `message_agent` | Sends one of the chat's agents a message, or stops it |
| `list_agents` | Lists the chat's agents, with what each is doing |
| `list_models` | Lists the models an agent can be started on, with the options each takes |
| `message_parent` | An agent's message to the chat that started it: a question, which ends its turn, or something to pass on |

The agent tools are planned and described in
[sub-agents/index.html](../ongoing/sub-agents/index.html): a chat's own four, and
`message_parent`, which only an agent has. Agents can't start agents.

`wait` is how a model waits longer than a script can: for CI, a review, a
deploy, a build or a process in the background. Models used to sleep in
scripts, up to the timeout and again (61 scripts in 26 chats, 2.5 hours,
before it), or ask me to tell them when something was done. Waiting in the
call itself would hold a job thread and the chat, and a restart would cut
it short, so instead it saves a `ChatWait`, and the model ends its turn.
`ChatWait.monitor`, a thread started at boot like `RubyProcess.monitor`,
wakes the chat once `wake_at` comes, with a message of mine
(`[Sent by overbee, not typed by me.]`) carrying the note the model left
itself, which starts its reply, or waits in the queue while one's going.
The wait's in the database, so a restart loses nothing, and one that came
due meanwhile wakes at boot.

- **`until`** is Ruby whose last value is truthy once the wait's done
  (`!%x(gh pr checks 13).include?("pending")`), which wakes the model early.
  It's linted and approved as a script is (a `:wait`, asked with how long
  and how often), then run once as part of the call, recorded as a
  `Script`, so a mistake, or a condition already true, comes back at once.
  After that it's run every `every` seconds (15 to 3600, 60 by default), on
  the chat's host, in the project's directory, as a script of its own,
  never in the chat's Ruby process, which may be gone by then, and as plain
  Ruby, without rbbot's extensions: a host's own ruby may not have their
  gems (the chat's process's ruby does), and their warnings would fill every
  check's output, as the first trial's did. Those checks
  aren't recorded as scripts, at one a minute: the wait keeps the count, and
  the last one's time and output, which the message gives. Three failing
  checks in a row end the wait, with the message saying why.
- **My messages don't end it.** The PR can be talked over and changed
  while the model waits, and it still wakes when it's due. A chat has one
  wait: setting another replaces it, and the model can cancel its own.
- **The chat page** shows it above the input (`ChatWaitComponent`), with
  the note, the check and how it's going, and Wake now, which sends the
  message at once, and Cancel. Archiving a chat cancels its wait. The CLI
  gets it in the chat's JSON (`wait`).
- `execute_ruby`'s description points to it, where the chat has it.

`web_search` searches the web, with what Settings → Web search sets up for
every chat (`WebSearch`, `SearchProvider`). Claude chats run with Claude
Code's own tools off, its WebSearch with them, and models had been scraping
DuckDuckGo's HTML in scripts, which it blocks.

- **Providers.** SearXNG, at a URL (best an instance of my own, with `json`
  among its `search.formats`), which needs no key, and Brave's Search API,
  with a key that's checked with Brave as it's saved, kept encrypted, and
  shown again only by its last four characters.
- **The default** is picked in Settings, SearXNG unless I pick Brave, and
  Brave is only the default once it's picked and has its key. The other,
  when it's set up too, is tried when the default fails or finds nothing.
- **The desktop app's overbee needs no setting up:** the native
  environment looks for SearXNG at `127.0.0.1:8888` (`config.x.searxng_url`;
  `OVERBEE_SEARXNG_URL` sets one anywhere), and the desktop app starts the
  package's (`nix/searxng.nix`) when nothing answers there (see
  [self-contained-desktop.md](../ongoing/self-contained-desktop.md)). A URL saved in
  Settings takes its place.
- **Hidden without one.** With neither ready (SearXNG answering its
  `/healthz`, checked at most once a minute, or Brave with its key), the tool
  isn't offered at all. Settings says which applies.
- It runs in overbee, not on the host, so the key stays there. It only
  reads, so it isn't approved, and a turn's searches run at once. Each is
  kept ten minutes (`Rails.cache`), and Brave's calls are spaced a second
  apart, its lowest plan's rate.
- What it returns is a numbered list (title, URL, age, snippet), and its
  description tells the model to read a result with the `fetch_text`
  extension, which gets a page as Markdown, without its scripts, styles,
  menus and footers, with Ruby's standard library alone.

The attachment tools work on the chat's project's attachments, the files
on its page (`Project#uploads`; see [chat-attachments.md](chat-attachments.md)),
and are offered only in a chat. Reading happens in overbee, where the files
are kept. Copying one onto the host (`save_to`) and uploading one off it
need my approval (a `:transfer`, asked with a sentence saying what goes
where, and the Ruby that does it on the host), and stream the bytes
(`Rbbot::Transfer`, through `Context#copy_to_host` and `#copy_from_host`),
100 MB at most. Each is recorded as a `Script` whose output says how much
was copied, never the bytes. An upload's blob is marked as the model's
(`source`, `chat_id`, `tool_call_id` in its metadata), so the project page
says which chat it came from. A reply shows one as `![alt](attachment:ID)`
(see The chat page).

`read_file` and `edit_file` act on the chat's host, relative to its
directory, like `execute_ruby`. They're implemented as Ruby that overbee runs
there, so they share its transport and logging. An edit goes through the same
approval as a script, shown as a diff.

`read_file` on an image (PNG, JPEG, GIF or WebP, up to 3 MB and 8000 pixels
a side) gives the model the image itself in a Claude chat: the host sends
its base64 after a line about it, and `Rbbot::McpServer` passes it on as
MCP image content, after its line of text. The call's result, as the chat
shows it, is that line (`Image: shot.png (PNG, 1100×700, 27.6 KB)`), and the
script's record keeps only the host's line, not the base64. A RubyLLM
chat's model is told it can't be shown the image, since overbee doesn't
know which of those models take images.

Built-in tools are written the same way extensions are (see Tool extensions),
so there's one tool interface, not two.

## Feasibility

This is practical, and most of it is assembled from parts that already exist.
Nothing here needs a capability the models or providers don't have.

### Providers

All three backends speak the OpenAI chat completions shape, tool calls
included: OpenRouter natively, Ollama through `/v1/chat/completions` (and its
own `/api/chat`), and DwarfStar as another OpenAI-compatible endpoint. So one
client covers all of them, and a "provider" is a base URL, an optional API key
and a model name.

Gotchas:

- **Ollama's context window.** Ollama's default context is small, and a
  tool-heavy chat outgrows it fast. It has to be raised, with
  `OLLAMA_CONTEXT_LENGTH` on frix's server, a Modelfile, or `options.num_ctx`
  on the native API (which the OpenAI-compatible endpoint doesn't take). A
  conversation that outgrows it isn't refused on `/v1`, which RubyLLM uses:
  Ollama silently drops the oldest messages, keeping the system prompt and
  the last one, and answers with a 200, saying so only in `prompt_tokens`.
  It's a 400 ("the prompt is longer than the context length…") only when
  even those don't fit. The native `/api/chat` refuses instead with
  `"truncate": false`, which `/v1` ignores. overbee compacts before it
  comes to that, and takes a reply whose prompt came back far short as the
  context overflowing (see Compaction, under The chat).
- **Tool calling quality varies.** Large models (DeepSeek, most OpenRouter
  ones) handle it well. Small local models emit malformed calls, call tools in
  prose, or loop. The harness has to tolerate a bad call (tell the model and
  carry on) and cap retries.
- **Ruby quality varies.** Weaker models write less idiomatic Ruby. The
  linter only warns (below), so style never stops a script.

### Libraries

- **[RubyLLM](https://rubyllm.com)** (`ruby_llm`) as the client. It supports
  Ollama, OpenRouter and any OpenAI-compatible base URL, defines tools as
  classes (`RubyLLM::Tool`), streams, and has Rails integration
  (`acts_as_chat`, `acts_as_message`, `acts_as_tool_call`) that keeps chats,
  messages and tool calls in Active Record. That covers the plumbing.
  The risk: it runs the tool loop for us, and we want a firm grip on that loop
  (approving scripts, stopping a run, capping retries). If its hooks
  (`on_tool_call`, halting a tool) aren't enough, the fallback is a small
  hand-written client over the chat completions API, which is a few hundred
  lines since every backend shares the shape.

  **Verdict, from RubyLLM 2.2.2: use it.** It has grown what we need. A
  tool's `ask` pauses its call until a person answers, and the chat is then
  `waiting?` with the question in `pending_questions`; `answer` and
  `complete` carry on, running the call again from the top. That's approval
  without a thread blocked on a click, and the specs drive a chat through
  approve and reject with `RubyLLM::TestHelper`'s scripted replies.
  `Chat#cancel` stops a stream or a tool round from another thread (Stop,
  along with `Rbbot::Context#stop` for the script), `with_tool_options(rounds:)`
  caps the tool rounds, `step` and `run_tools` advance the loop one move at
  a time if we ever want to, `ask` takes a block of streamed chunks, and the
  `acts_as_*` models persist decisions across restarts. Arguments that don't
  fit a tool come back to the model as an error. So the
  hand-written client isn't needed. If it ever is, `Rbbot::Tools.functions`
  and `Rbbot::Tools.call` are the seam it would use.
- **Prism** (built into Ruby 4) for a fast syntax check with line and column,
  before the linter ever runs.
- **standard** (and the RuboCop it wraps) for linting, called in process
  rather than through the CLI, to skip RuboCop's boot time on every script.
- **SQLite FTS5** (built into SQLite) for searching scripts. No extra service.
- **Turbo Streams over Action Cable** for the GUI's streamed replies (see
  Streaming).
- **Commonmarker** to render the model's Markdown on the server, and
  **Rouge** to highlight code, Ruby scripts above all.

### The `execute_ruby` pipeline

1. **Parse** with Prism. A syntax error goes straight back to the model with
   its location.
2. **Lint** with standard, without autocorrect. Offenses are warnings, not
   errors: the cop names, lines and messages go back with the output, so the
   model drifts toward standard's style. Each cop is mentioned once in a
   chat, to save context. `Lint/UselessAssignment`, `Style/GlobalVars` and
   `Lint/Void` are off, as they'd flag values deliberately left for later
   (see [persistent-ruby.md](persistent-ruby.md)).
3. **Run** the script exactly as written (see "Where scripts run").
4. **Record** the script (as written and as run), the lint result, stdout,
   stderr, exit status, duration, model, chat, host and directory.

Standard turns off RuboCop's Metrics cops, so "break it into methods" is a
prompt instruction, not something it enforces. We could turn on
`Metrics/MethodLength` and friends as advice that comes back with the output
but doesn't reject the script.

### Where scripts run

A chat belongs to a host and a directory (see Interface). The script runs
there, as a shell in that project would: `ruby -` with the script on stdin,
through `Host`'s existing argv/SSH path, in the chat's directory, with
`Host::INHERITED_ENV` so none of overbee's own ruby, gems or secrets leak in.

Linting happens in overbee, so hosts only need a `ruby`. If a host has none,
overbee could put one there the way it does the editor (`nix copy` of a store
path).

Each run needs a timeout, a cap on how much output goes back to the model
(with the rest kept for me), and a way for me to stop it.

### Safety

Scripts run as me, unsandboxed, on real machines. Reading them is the point,
but reading them afterwards doesn't stop one from doing damage. Options, from
loosest to tightest:

- Run everything, audit after.
- Approve each script in the GUI before it runs. Readable Ruby is what makes
  this bearable.
- Per-chat mode: approve, or auto-run, switched in the GUI.
- Sandbox with bubblewrap (read-only home, writable project directory).

Approval per chat seems the right default to start with.

Bubblewrap (`bwrap`) is the unprivileged sandbox Flatpak uses. It runs a
command in new Linux namespaces with a filesystem built from bind mounts, so
the script sees only what's mounted. It needs no root or daemon, and it isn't
as strong a wall as a VM. For rbbot it could look like
`bwrap --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp --tmpfs ~/.ssh
--bind $DIR $DIR --chdir $DIR --unshare-all --share-net --die-with-parent ruby -`.
That makes everything read-only except the project, hides SSH keys, and keeps
the network (drop `--share-net` to cut it). Each SSH host needs its own
`bwrap`. Later, maybe.

### Search

Scripts live in the database, and one FTS5 index, `history_search`, covers
them with everything else in chats: messages, the model's thinking, and its
other tool calls. The GUI searches a project's chats, or every project's. The
`search_history` tool lets a model find how a similar task was done before and
reuse it, what another chat decided, or what its own chat said before it was
compacted. It searches the chat's project unless told other projects, or all
of them, and takes chats by id or slug, kinds and a date range. It reads an
entry whole by its ref (`script:812`), or a chat from the start, a page at a
time (`chat`, `offset`), with times at the chat's host's offset.

### Environment discovery

When a chat starts, a probe (itself a Ruby script, run the same way) gathers
hostname, OS and kernel, Ruby version, working directory, git branch and
status, and the date, and that goes in the system prompt. It's cheap and saves
the model a round trip on nearly every chat. Anything else is a script.

## Skills

Skills follow the [Agent Skills](https://agentskills.io) format, the open
standard that started as Claude Code's skills (Anthropic published it in
December 2025). Codex, Cursor, Augment and others read it.

### The standard

- [The specification](https://agentskills.io/specification) defines a skill as
  a directory holding a `SKILL.md`: YAML frontmatter, then Markdown
  instructions. The frontmatter has `name` (required, 1–64 characters of
  lowercase letters, digits and single hyphens, matching the directory name),
  `description` (required, up to 1024 characters, saying what it does and when
  to use it), and the optional `license`, `compatibility` (environment needs),
  `metadata` (string to string map) and `allowed-tools` (experimental, tools it
  may use without asking). The optional directories are `scripts/`,
  `references/` and `assets/`, and paths inside a skill are relative to its
  directory.
- [The client guide](https://agentskills.io/client-implementation/adding-skills-support)
  says how a harness like rbbot uses them. It loads them by **progressive
  disclosure**: name and description for every skill at the start, the full
  `SKILL.md` body when the model activates one, and bundled files only when
  the instructions call for them.
- **`.agents` is a skills convention, not a broader standard.** The spec
  doesn't say where skills live. The guide recommends scanning
  `<project>/.agents/skills/` and `~/.agents/skills/` alongside a client's own
  directories (`.claude/skills/` and so on), so skills installed for one client
  are seen by every client. It defines nothing else under `~/.agents`.
  `AGENTS.md`, the project-instructions file Codex and others read, is a
  separate convention, at the project root rather than in `.agents`.

### How rbbot uses them

- **Discovery**, from six scopes, with later ones overriding earlier ones by
  name (a shadowed skill is logged). The first three are the server's, on
  the machine running overbee, whichever host a chat's on: nax's, in
  production, or a desktop's own server's. They're scanned each time a
  catalog's made, so a new or changed skill shows from the next reply.
  1. `built_in`: `lib/rbbot/skills/` in overbee: skills written for rbbot
     and no other harness, so they can assume its tools and Ruby-only style,
  2. `user`: `~/.agents/skills/`, shared with other agents,
  3. `user_overbee`: `~/.config/overbee/skills/` (under `XDG_CONFIG_HOME`),
     skills for this overbee alone.

  The last three are the project's, in the chat's directory on its host,
  listed by the environment probe:
  4. `project`: `<project>/.agents/skills/`,
  5. `project_overbee`: `<project>/.overbee/skills/`,
  6. `project_rbbot`: `<project>/.rbbot/skills/`.

  The guide warns that an untrusted repository can inject instructions
  through its skills, but every project used with rbbot is trusted, so
  there's no trust check. Overbee's own `.agents/skills/` is for agents
  working on overbee, and only matters here when a chat's project is
  overbee.

  `.claude/skills/` isn't scanned.

  `lib/rbbot/skills/` is read from overbee's own checkout. Skill
  directories aren't Ruby constants, and a skill's `scripts/` may hold `.rb`
  files, so it's added to `config.autoload_lib`'s `ignore` list (beside
  `assets` and `tasks`) to keep Zeitwerk out of it.

  Each scope's directory is scanned for subdirectories with a `SKILL.md`,
  without following symlinks. The skills in `~/.agents/skills` today each hold
  a symlink to their own directory, which would loop. The project's scans
  are part of the environment probe, so they cost no extra round trip.
  Chats probed before the server's scopes moved off the host have a `user`
  listing in their environment, which is ignored.
- **Parsing is lenient**, as the guide recommends. A name that doesn't match
  its directory gets a warning, and a missing description, or YAML that won't
  parse, skips the skill. Diagnostics show in the GUI.
- **Catalog**: name and description of each skill, listed in the
  `activate_skill` tool's description, with the name parameter an enum of the
  skills that exist. If there are no skills, there's no tool.
- **Activation**: `activate_skill` returns the body, with frontmatter
  stripped, wrapped in `<skill_content name="...">`. That comes with the
  skill's directory and a list (not the contents) of its other files. A
  server's skill used on another host has its directory copied there first,
  as a tar through `Rbbot::Transfer#unpack`, to
  `~/.cache/overbee/skills/<name>-<digest>`, named by a digest of its files
  so a copy is made once and a changed skill gets a new one. That's the
  directory the model's given, so its scripts can reach the files. A skill
  with no other files isn't copied, and is given with no directory. Typing
  `/name` in the GUI activates one directly. Skills already loaded aren't
  loaded twice, and they're kept if older messages are ever trimmed.
- **Skills meet Ruby-only.** Skills tell the model to run shell commands and
  their own `scripts/`. In rbbot those run from Ruby, through `system` or
  `Open3`, and `activate_skill`'s description says so.
- `allowed-tools` is ignored at first. Later it could let a skill's scripts
  skip approval.

## Tool extensions

How to write one is in [rbbot_extending.md](rbbot_extending.md), along with
Ruby extensions.

A tool is a Ruby class in overbee, one per file, under `lib/rbbot/tools/`, and
every class there is registered. They're kept out of `app/` because they're
extensions, not the app's own code. The built-in tools live there too, so
there's one way to write a tool. `config.autoload_lib` already autoloads
`lib/`, so `lib/rbbot/tools/read_file.rb` defines `Rbbot::Tools::ReadFile`,
and in development a new or changed tool is picked up without a restart. The
registry finds them by listing the directory (not by subclass tracking, which
misses classes not yet loaded in development).

A tool declares its name, description and parameters, and implements `call`,
which gets the arguments and a context: the chat, its host and directory,
helpers to run Ruby there (`context.run_ruby`, which goes through the same
lint, approval and recording as `execute_ruby`), and a way to ask for
approval. Tools are our own small base class, `Rbbot::Tool`, so they don't
depend on the client, and `Rbbot::RubyLlmTool` wraps each as a
`RubyLLM::Tool` bound to a context.

Extension code runs inside overbee, on nax, as trusted code from the repo.
Anything it does on a host goes through the context, so it's visible and
recorded like everything else.

## As built

Everything in the plan above is built, but what's under Later. These are the
details, and where they differ from the plan.

### Projects and the dashboard

- `Project` (host, key, directory, `accessed_at`) is saved the first time
  a project is opened; the tproj class is `TprojProject`. `HostProjects`
  puts a host's tproj projects, tmux sessions and records together, as the
  plan says, and does the dashboard's listing.
- Routes are `hosts/:host_name/projects/:key` (the page),
  `/terminal` and `/editor`. `/terminal` is a GET, since it's a link:
  it goes to a running session, or launches tproj's in the terminal page as
  before, through the socket, which checks the origin. For a project that
  isn't tproj's, it starts a session, but only when the browser says the
  request came from overbee's own pages (`Sec-Fetch-Site`), and otherwise
  goes to the project page.
- On a phone, the project page's Terminal and Editor are icons.

### Links between the terminal, editor and rbbot

The terminal finds its project with `HostProjects#for_session` (the
project with that session, or the tproj project launching it), and its menu's
links are `TerminalLinksComponent`. The one-color logo is
`app/assets/images/rbbot-icon.svg`, drawn on a 16-pixel grid, which the
terminal inlines and `editor_workbench.js` copies. The editor's back button
and commands now talk about projects (`overbee.projects`, sending
`projects`); the editor page still takes `sessions` too, from an editor server
started with the extension from before.

### Models

- `ModelServer` (name, base URL, encrypted key, kind) and `LlmModel` (not
  `Model`, which RubyLLM's Rails generator would make) with `enabled`,
  `missing`, `context_length` from the server, `context_length_override` set
  by hand, `max_context_length` and `supports_tools`. `ModelServerClient`
  fetches the lists. Pages are `/models` and `/models/servers/:id`.
- **Kind**: Ollama, OpenAI-compatible or OpenRouter, chosen in the form or
  detected: OpenRouter by its host, Ollama by `/api/version` answering beside
  the URL. An Ollama URL typed without `/v1` gets it. A Claude subscription
  is a fourth kind, added by a form of its own, with a config directory in
  place of the URL and key, so `base_url` can be empty (see Claude).
- **Ollama's context length** is `/api/ps`'s for a loaded model, or else a
  Modelfile's `num_ctx` from `/api/show`. `OLLAMA_CONTEXT_LENGTH` can't be
  asked for, so with neither it's unknown, shown dimmed as the model's
  maximum (from `/api/tags`) until it's set by hand or the model is loaded
  at a refresh. A length once learned is kept after the model unloads.
- **OpenRouter** lists its models to anyone, so a key is checked against its
  `/key` endpoint. Its list's `supported_parameters` gives tool support, as
  `/api/tags`' capabilities do for Ollama; a model without it is badged.
- **OpenRouter's catalog** is `CatalogProvider`, `CatalogModel` and
  `CatalogEndpoint` (one per model and provider), replaced whole by
  `ModelServer#refresh_catalog`, which `ModelCatalogJob` runs
  (`#refresh_later` starts it, on adding the server, changing its URL or key,
  and Refresh). `OpenRouterClient` (a `ModelServerClient`) fetches it.
  Progress is in `catalog_progress`, broadcast to the page, which a refresh
  broadcast reloads at the end; one silent for 10 minutes was cut short by a
  restart. A model whose endpoints can't be had is left without providers,
  and `catalog_error` says how many.
- **An OpenRouter model** is an `LlmModel` with `providers` (slugs, sorted)
  and `zero_retention`, unique per server with its model id; only configured
  ones are kept (the migration deleted an OpenRouter server's disabled ones).
  `ModelServer#add_catalog_models(ids, providers:, zero_retention:)` adds
  them, and `LlmModel#apply_catalog` takes its name, the longest context
  and the highest prices (`input_price`, `output_price`, dollars per million
  tokens) of its pinned providers, or the model's own unpinned. A refresh
  marks it missing when OpenRouter, or every pinned provider, no longer has
  it. Removing one deletes it, and its chats keep `llm_model_name`, which is
  now `LlmModel#label` (its id and pinned slugs).
- **Routing**: `LlmModel#provider_options` is OpenRouter's `provider` body,
  in `Endpoint#provider_options`, which `ChatReply.client` passes to
  RubyLLM's `with_provider_options`. Pages: `GET
  /models/servers/:id/catalog` (JSON, with an ETag), `POST
  /models/servers/:id/models` and `DELETE /models/:id`.
- Changing a server's URL, key or kind asks it again, and isn't saved unless
  it answers. Its key can be removed by a checkbox in the edit form.
- For the chat: `LlmModel.pickable` (enabled and not missing, by server
  name), `LlmModel.picker_groups` (`{ server => models }`),
  `#effective_context_length`, `#endpoint` (base URL, key, model id, kind)
  and `LlmModel.short_tokens(131072)` (`"128k"`). Deleting a server deletes
  its models; a chat keeps its model's name (see The chat).
- The key's encryption keys derive from `secret_key_base`
  (`config/initializers/encryption.rb`, as for underbee's tokens), not
  keys of their own in the credentials.

### The engine

What the chat is built on, all in `lib/rbbot/` but the `Script` model:

- **`Rbbot::Lint.check(source, mode:)`**: Prism, then standard in process,
  with no autocorrect. Returns a `Result` with the syntax errors (which
  reject the script), the offenses and Metrics advice. The mode
  (`Rbbot::LintMode`) says what the offenses do: informational, the
  default, makes them warnings, and the script runs; blocking rejects the
  script with them, for the model to send again (advice never blocks);
  disabled skips standard, leaving only Prism. Settings → Context sets
  every model's mode (`Setting.lint_mode`), and a model's popover on the
  Models page its own, which `execute_ruby`'s description follows: it
  says nothing of linting when it's disabled. Records from before linting
  was informational keep their corrected source and diff. The config is built once; the first check
  costs about half a second, and later ones a few milliseconds.
- **`Rbbot::Runner`**: `ruby -C <directory> -e <wrapper>` through `Host`'s
  argv/SSH path, with `Host.child_env`. The wrapper reads the script from
  stdin and runs it with `ruby -` in a process group of its own, then waits
  on stdin. Overbee holds stdin open, so closing it stops the run: over SSH
  the remote wrapper sees the end of its input and kills the script's
  group, which killing the local ssh alone wouldn't. Anything left a few
  seconds later is killed locally. The script's leftover background
  processes die with it. `start` returns a `Run` that can be `stop`ped from
  any thread and `wait`ed on, with a timeout (666s by default) and output
  streamed to a block. Up to 4 MB of each stream is kept.
- **`Script`**: every script run, or refused, with its status (`running`,
  `ran`, `timed_out`, `stopped`, `failed`, `rejected` for a syntax error,
  `declined` by me), source as written and as run, lint result, output,
  exit status, duration, model, host name, directory, and `chat_id` and
  `tool_call_id` columns for the chat's records to associate. `tool` says
  which tool ran it: `execute_ruby`, or overbee's own Ruby for `read_file`,
  `edit_file`, `activate_skill` and the probe, which aren't linted.
  `execute_ruby`'s scripts are indexed by `HistorySearch` (see Search under
  the chat's implementation).
- **`Rbbot::Context`**: host, directory, chat, model, timeout, an approver,
  and an output callback. `run_ruby(source, tool:, lint:, approve:)` lints,
  asks for approval, runs and records, returning the `Script`.
  `request_approval(kind, payload)` asks the approver, a callable taking
  `(kind, payload, context)` and returning a `Rbbot::Approval`.
  `Rbbot::Approval::AUTO` is auto-run; `Approval.poll` helps an approver
  that blocks on a record the GUI sets. Under RubyLLM, `RubyLlmTool` asks
  through the chat instead, with a question whose fields are `decision`
  (`run` or `reject`) and an optional `reason`. `stop` kills the running
  script and refuses more. `environment` and `skills` probe the host once.
  `copy_from_host` and `copy_to_host` move a file's bytes, after a
  `:transfer` approval, through `Rbbot::Transfer`: `ruby -e` in the runner's
  launch line, its stdout or stdin streamed to or from an IO in overbee
  rather than kept, so they're as big as the limit says, not 4 MB. An upload
  to the host goes through a temporary file beside the target, renamed only
  once it's all there.
- **`Rbbot::Tool` and `Rbbot::Tools`**: a tool declares `description` and
  `parameters` (JSON Schema), and implements `call(arguments, context)`,
  returning the text the model reads; it may override `description`,
  `parameters` and `available?`, which take the context. `Tools.all` lists
  `lib/rbbot/tools/*.rb`, `Tools.functions(context)` gives the chat
  completions schemas, and `Tools.call(name, arguments, context)` runs a
  call, telling the model about a bad one rather than raising.
- **`Rbbot::SkillCatalog`** and **`Rbbot::Probe`**: the probe gathers the
  host's facts and lists its project's skill scopes in one script, and
  `Probe.prompt(environment)` writes the system prompt's section. The
  catalog merges the scopes, keeps diagnostics, and builds what
  `activate_skill` returns. Which skills a chat has loaded is kept on the
  context (`activated_skills`), so a chat that outlives one passes them on.
- **`Rbbot::Extensions`**: the files in `lib/rbbot/ext/`, Ruby for the
  host, with `# rbbot-gem:` and `# rbbot-doc:` comments at the top. Their
  docs are added to `execute_ruby`'s description, and together they make a
  prelude, which the runner's wrapper requires before each linted script
  (the model's), from a file of its own, so line numbers stay the script's.
  The probe lists the gems they need that the host hasn't got, and they're
  installed then, into `~/.cache/overbee/rbbot/gems/` on the host, which the
  prelude puts ahead of the host's own gem paths. The first two give
  scripts Faraday and ActiveSupport's core extensions. See
  [rbbot_extending.md](rbbot_extending.md).
- `edit_file` reads the file on the host, makes the edit in overbee, asks
  for approval with the diff, and writes it only if the file hasn't changed
  since (by its SHA-256). Under RubyLLM's ask, a tool runs again from the
  top once answered, so the read is recorded twice.
- `search_scripts` also took a script's `id`, to read one whole. It's since
  become `search_history`, whose `id` is a ref such as `script:812`.
- `Host#command` (the argv, local or over SSH) is public, for the runner.

### Persistent Ruby processes

A chat's `execute_ruby` scripts run in one long-running Ruby process of
its own, so what a script defines is there for the next; everything else
(the probe, `read_file`, `edit_file`, `activate_skill`, installs) still
runs as a one-off through the runner. The plan and what was built are in
[persistent-ruby.md](persistent-ruby.md).

- **`lib/rbbot/resident/server.rb`**, run on the host by the project's
  ruby in its dev shell (`Runner::LAUNCH`), with the project's bundle set
  up first when it has a `Gemfile.lock`, then the prelude. It listens on
  a Unix socket in a private directory
  (`$XDG_RUNTIME_DIR/overbee/ruby/<instance>/chat-29.sock`, one directory
  for each overbee database), evaluates each script in `TOPLEVEL_BINDING`
  on a thread of its own, and answers with output frames and a result:
  the exit status, the last value pretty-inspected, and what the script
  defined. It defines `Execute` for scripts and the REPL.
- **`lib/rbbot/resident/client.rb`**, run with the host's ruby or
  rbbot-ruby for each request, starts the process when there's none (under
  a lock) and passes frames on. Closing its stdin stops a run, as with the
  runner.
- **`Rbbot::Resident`** builds the client's command and reads its frames
  (`Resident::Run`, like `Runner::Run`); `Context` uses it for the model's
  scripts in a chat.
- **`RubyProcess`** records each process's life, for the sidebar's and
  dashboard's lists, the note a script gets when it started a fresh
  process, and the line the system prompt gets when the chat's process is
  gone. All are stopped when overbee boots, and checked every minute.
- **The REPL**: `RubyProcessesController#show` is the terminal page with a
  `ReplConnection`, whose PTY runs the client's attach, which hands the
  PTY to the process for Pry. The CLI's `/pry` uses the same socket at
  `/api/chats/:slug/repl`.

### The chat

- **Persisted by hand, not `acts_as_chat`.** RubyLLM's Rails models want
  Active Storage (`has_many_attached`), its own model registry, usage and
  queued-message tables, and a provider configured globally. Instead, our
  own records are rebuilt into a plain `RubyLLM::Chat` on each reply, but a
  Claude chat's, which Claude Code's session holds (see Claude).
- **Records**: `Chat` (project, `llm_model` with `llm_model_name` kept on
  it, since deleting a server nullifies the reference; `auto_run`,
  `archived_at`, `status` of idle, generating, waiting, interrupted or
  failed, with `error`; `activated_skills`; `environment`, the probe's,
  kept from the first reply; `title` from the first message;
  `last_message_at`). `Message` (role `user`, `assistant` or `compaction`, content,
  thinking, token counts, `context_tokens` and `context_length`,
  `tokens_per_second`, first and last streamed token times, `interrupted`).
  `ToolCall` (message, the provider's `call_id`, name, arguments, status of
  pending, running, waiting, done or stopped, `question`, `decision` of run
  or reject with a `reason`, and `result`). A tool's result is kept on its
  tool call, not as a message of its own, and the rebuilt conversation gets
  it from there. Scripts belong to their chat and tool call.
- **Search**: `HistorySearch` is one FTS5 table, `history_search`, over
  messages, their thinking, `execute_ruby`'s scripts (source and output) and
  other tool calls (name, arguments and result), but compactions' summaries,
  overbee's own scripts, and `search_history`'s own calls. A row's id is
  the record's id × 8 plus its kind's code, so callbacks replace a record's
  row without a scan, as a streaming message's is many times; kind, record,
  chat and time (epoch seconds) are `UNINDEXED` columns to filter by. Each
  word is matched as a prefix, quoted so FTS5's syntax can't trip on a
  query, and the kinds are ranked together by one bm25. Rails 8.1's
  schema.rb keeps virtual tables, so there's no `structure.sql`, and since
  it can't keep triggers, `update_all` and `delete_all` miss the index. The
  `search_history` tool, `ChatSearch` and `GlobalSearch` all query it.
- **The client**: `ChatReply.client(llm_model)` makes a chat in a
  `RubyLLM.context` of its own, so servers don't share configuration across
  threads: Ollama through RubyLLM's Ollama provider (Chat Completions at the
  server's `/v1`), OpenRouter natively, and anything else as OpenAI with
  `protocol: :chat_completions` and a dummy key if it has none. The system
  prompt is `ChatReply::INSTRUCTIONS`, the probe's environment, and the
  skills catalog.
- **The reply**: `ChatReplyJob` runs `ChatReply` (or `ClaudeReply` for a
  Claude model; see Claude), which streams into a message created at the
  first chunk, saving and broadcasting it (the whole `messages/_message`
  partial, replaced) at most every 0.25s, and finishes it from RubyLLM's
  `after_message`, which also creates its tool calls and records their
  results. The page subscribes with `turbo_stream_from chat`;
  `chats/_status` (status, Stop, the last reply's figures) is broadcast
  too. Tool rounds aren't capped, so a reply runs until the model answers
  or I stop it, but 3 bad tool calls in a row stop the model.
- **Approval** is RubyLLM's `ask`, through `RubyLlmTool`. When the reply
  pauses, its calls are saved as waiting with their questions, the chat is
  `waiting`, and the job ends. `Chat#decide!` records Run or Reject, and once
  none is undecided starts another job, which rebuilds the conversation,
  runs the round again to the same questions (linting again, which is
  cheap), answers them from the records and goes on. A question that comes
  out otherwise the second time, as an edit's diff does when the file
  changed meanwhile, is asked again rather than answered. A message sent
  instead rejects what's waiting. A Claude chat's reply doesn't end to
  wait: it waits in its thread, inside the MCP call, and `decide!` only
  tells it to go on (`ChatReply.awaits_decisions?`).
- **Queued messages**: a message sent while the model's generating is a
  `QueuedMessage` (`Chat#queue!`), shown faded below the chat with a button
  to cancel it. Once a reply ends idle, `ChatReplyJob` sends every one
  queued, in order, as one message of mine (`Chat#send_queued!`). A reply
  that's stopped, fails or waits on me leaves them queued, and my next
  message takes them along ahead of it. The check and the send are one
  transaction, so a reply ending as I queue can't strand or double-send one.
  The API queues one the same way, and rbbot-cli shows the queue above its
  input (see `rbbot-cli.md`).
- **Compaction**: Compact in the chat's ⋮ menu, or `/compact`, with any
  instructions after it, from the web, the API or rbbot-cli
  (`Chat#compact!`, `Compaction`). It adds a `compaction` message and runs
  as a reply, so the chat's busy, Stop works, and what I send meanwhile is
  queued. The chat's model is given the conversation without tools, and
  asked for a summary under fixed headings, which streams into the
  compaction. Once it's written, every message before it is marked
  `compacted`, the chat's Claude session and activated skills are dropped,
  and from then on the model's given the summary, as my message in
  `<compacted_context>`, and what's come since (`Message.in_context`). A
  Claude chat's compaction resumes its session, so the model summarizes
  all of it, with the cache; its tools are still offered, but every call's
  refused, and none is recorded. The next reply starts a new session, given
  the summary as the conversation so far. A compaction that's stopped or
  fails, or comes back empty, is marked interrupted and compacted itself,
  and the conversation's as it was. Compacting again summarizes the last
  summary and what's come since. The messages before a compaction look and
  search as before; the compaction's a line across the chat, and its
  summary isn't indexed or shown, but loaded into a popover by its eye
  (`compactions#show`, a lazy Turbo Frame). The API sends a compaction
  with no content, and rbbot-cli draws it as a rule.
- **Auto-compaction**: overbee compacts a chat by itself before the model's
  sent more than its threshold (see [auto-compaction.md](auto-compaction.md)
  for what was checked and decided), and nothing else compacts: Claude Code's
  own is switched off (`DISABLE_AUTO_COMPACT`, `DISABLE_COMPACT` in
  `ClaudeCli::REPLY_ENV`), and so is RubyLLM's (`with_compaction(false)`,
  `with_context_budget(nil)`). A `compact_boundary` that turns up anyway is
  logged as a warning, and the reply goes on.
  - **The threshold** is per model (`LlmModel#auto_compact_threshold`): its
    `auto_compact_at`, or else 80% of its context length, kept 32k (or a
    quarter of it) short of it, and 400k at most, rounded down (400k for
    1M, 200k for 256k, 99k for 128k, 24k for 32k). Ollama's models without
    a length use their maximum.
    The Models page sets it, or turns it off, in each row's popover, and the
    row shows it ("1M · compacts at 400k"). Each chat has its own switch,
    "Auto" on the Compact row of its ⋮ menu (`ChatCompactItemComponent`).
  - **Due**: on for the chat and its model, and the estimate's at the
    threshold (`Chat#compaction_due?`). The estimate
    (`Chat#context_estimate`) is the last reply's context as the provider
    counted it, plus what's come since, at 3 characters a token.
  - **Before my message**: a message that makes the chat due is queued, and
    the chat's compacted first (trigger `before_message`). The queue's sent
    once the summary's written, whole, after it.
  - **Between tool calls**: each result's added to the round as it comes
    back, and once the next request would be over the threshold, the reply
    stops at the end of the round (RubyLLM's `Tool#halt`, or for Claude an
    interrupt on its stream-json `control_request`), is compacted
    (`mid_reply`), and carries on.
  - **Overflow**: a request the model refuses as too long
    (`ContextLengthExceededError`, Claude Code's `blocking_limit`, or a bad
    request within 32k of the length), or one Ollama answered from part of
    the conversation (`ChatReply#truncated?`), is compacted (`overflow`) and
    carries on, or with auto-compaction off fails, saying to compact.
  - **Carrying on**: after `mid_reply` or `overflow`, overbee sends
    `Compaction::CARRY_ON`, with my last message (cut to 8,000 characters at
    each end), as a message marked "[Sent by overbee, not typed by me.]". A
    chat compacted twice in a row with no output between fails instead.
  - **The summary's written however it fits** (`Compaction.way`): from the
    whole conversation; or from its records, as text, in a fresh
    conversation without tools; or in pieces (`Compaction::Pieces`), each
    summarized with the summary so far. Each falls back to the next if the
    model overflows. The chat's model writes it, unless the conversation
    doesn't fit it, as when the chat's been switched to a smaller one: then
    the model that wrote the last reply does, if it fits
    (`Chat#compaction_summarizer`, kept as the compaction's
    `summarizer_model`).
  - **Shown**: the compaction's line says why ("Compacted mid-reply, at
    405k"), as rbbot-cli's rule does; the status line's context tooltip adds
    "compacts at 400k"; the API has `auto_compact`, `auto_compact_at`,
    `trigger` and `trigger_tokens`.
- **Concurrency**: `Chat#decide!` and `#resume!` are conditional UPDATEs,
  so a double click or a second tab can't answer a call twice or start two
  replies. A job that finds the chat's reply still registered (the one
  before it, just stopping to wait on me) tries again a second later. A
  script's output is rendered on the runner's reader thread, inside
  `with_connection`, so the connection goes back to the pool, and so are
  Message's and Script's search-index callbacks. Active Job's async pool
  is `RAILS_MAX_THREADS + 5`, and the database pool
  `RAILS_MAX_THREADS * 4 + 20`, for a Claude reply waiting on me (see
  Claude). SQLite runs in WAL mode with Rails' IMMEDIATE transactions and a
  5s busy timeout.
- **Stop**: `ChatReply` keeps the replies running by chat id, in process.
  `Chat#stop!` cancels the RubyLLM chat and stops the context's script; the
  message keeps what streamed, marked interrupted. A chat waiting on
  approval is stopped by closing its waiting calls. A Claude chat's Stop
  signals `claude` instead.
- **Restarts**: Puma's `after_booted` (`config/puma.rb`) calls
  `Chat.interrupt_unfinished!`, so `rails runner` and the console don't.
  Waiting chats stay waiting, but a Claude chat's, whose reply waited in a
  thread that's gone.
- **Token figures**: output tokens from the provider's usage (Ollama's
  `/v1` streams it), else the chunks counted; the rate from the first chunk
  to the last; context as prompt (input plus cache) and output, against
  `effective_context_length` at the time. `Message#stats` writes them as
  `41 tok/s · 12k / 128k`. A stopped stream has no usage, so only a rate.
- **Routes**: under `hosts/:host_name/projects/:key`, `chats` (create, with
  `content`, `llm_model_id` and `auto_run`), `chats/:id` (show, and update
  of `chat[llm_model_id]` and `chat[auto_run]`), `chats/:id/stop`,
  `/archive` and `/unarchive`, `chats/:chat_id/messages`, and
  `chats/:chat_id/tool_calls/:id/approve` and `/reject` (with `reason`).
  The views are `chats/_chat`, `_new`, `_sidebar` and `_status`,
  `messages/_message`, and `tool_calls/_tool_call` and `_approval` (see
  The chat page for the rest).
- **Tried on frix's Ollama**: qwen3.6:35b and gemma4:12b both counted files
  with a script, read a file and answered correctly, at about 70 and 27
  tokens a second. frix's Ollama loads models with a 262144 context, so the
  small default isn't a problem there, but a model's length is unknown
  until a refresh finds it loaded.

### The chat page

- **Layout**: `ProjectPageComponent` is a daisyUI drawer, `lg:drawer-open`,
  with `sidebar`, `chat` and `menu` (the chat's ⋮, with Archive) slots. The
  header's button opens the drawer below `lg`, and from `lg` up docks or
  hides it; hidden is kept in `localStorage` (`sidebar_controller.js`).
- **Sidebar** (`chats/_sidebar`): search, New chat, and a `chat_list` turbo
  frame holding `chats/_list`: the active chats, the archive
  (`chats?archived=1`) or search results (`chats?q=`), from
  `ChatsController#index`. Its entries (`chats/_item`) are kept up to date
  by broadcasts to `[project, :chats]` from `Chat#broadcast_item`: moved to
  the top on a new message, replaced on a new status or title, removed when
  archived. `ChatSearch` asks `HistorySearch` for the project's messages,
  scripts and tool calls, ranked together by bm25, and each result opens its chat at
  `#message_N` or `#tool_call_N`, which `chat_controller.js` scrolls to,
  opens and outlines.
- **Messages**: `MessageComponent` and `ToolCallComponent`, which the
  partials render. The model's Markdown is `Markdown.to_html`: Commonmarker
  with GitHub's extensions, links opening a new tab, and code blocks
  highlighted by Rouge, coloured in `application.css` with GitHub's light
  and dark palettes through `light-dark()`, which follows the daisyUI
  theme's `color-scheme`. The model's HTML is kept, sanitized to an
  allowlist of tags and attributes: no forms, iframes, ids or classes, and
  styles cleaned by Loofah. Scripts run, but never in the page
  (`Markdown::Embed`): a ```` ```html embed ```` block, or the model's own
  `<script>`, is an `<iframe sandbox="allow-scripts" srcdoc>` without
  `allow-same-origin`, so its origin is opaque and it can't reach my
  cookies or overbee's pages. One loading only from trusted hosts runs by
  itself, under a CSP in its page that lets it fetch only from them; one
  loading from anywhere else (or a relative URL) waits for a click, as
  media does, and then runs unlimited. It posts its height to the page,
  which sizes its frame. Images show (`Markdown::Media`),
  and an image of a video or audio file, a YouTube or Vimeo video, or a
  tweet is its player, in a sandboxed iframe for the last three; the
  model's own embed code for them works too. A tweet renders dark, with no
  scrollbar, and `tweet_controller.js` makes it light on a light page (a
  broadcast is rendered once for everyone, so the server can't know). The
  page would fetch URLs the model wrote, which a model led astray by something it read could fill
  with what it read, so media loads by itself only from trusted hosts
  (`Markdown::Trust`): the domains in Settings' Trusted media
  (`TrustedMediaHost`, seeded with Wikipedia, Giphy, Google's image search,
  my sites and the players), hosts without a dot (the tailnet and the local
  network) and `.local` ones, but never an IP address. Anything else is a
  button saying what it is and from where, with the URL on hover, and the
  media in a `<template>` till it's clicked (`blocked_media_controller.js`,
  which remembers it for the tab). A message with media is morphed rather
  than replaced when it's broadcast (`application.js`), so players keep
  playing as the reply streams, and what I loaded stays loaded.
- **Attachments** (`Markdown::Attached`): `![alt](attachment:ID)` shows
  the project's attachment of that id, and `[text](attachment:ID)` links to
  it, resolved against the chat's own project only (`Attachments`, one
  query for each id a render), so another project's id is "not found". They're
  overbee's own, so they load without a click, and show only as
  `UploadsController::INLINE` would serve them: an image, a video or audio
  player (an SVG as an `<img>`, which runs no script), and a link for
  anything else. Images and links go to the attachment's page
  (`AttachmentsController`), which has View Raw and Download. Opened by itself, an attachment is served
  sandboxed (`sandbox allow-scripts`, no `allow-same-origin`), so an SVG's
  script runs in an opaque origin, fetching nothing. An HTML page isn't: its
  scripts run in overbee's own origin, with all it can do. My messages stay as typed, but the
  `[Attached: …, attachment:ID]` line the composer puts in for a file
  dropped or pasted on it (uploaded to the project, as on its page) shows
  the file the same way.
- **Tool calls**: a `<details>` each, open while waiting on me. Broadcasts
  replace a message whole, so `chat_controller.js` puts back the tool calls
  I opened or closed. They're always shown.
- **Live output**: `ChatReply` passes `Context#on_output`, and broadcasts the
  running `execute_ruby` call (`ToolCall#broadcast_live_output`) with the
  last 64 KB of its output, every half second. Ruby buffers a pipe, so the
  runner's wrapper requires a file from a private temporary directory that
  syncs `$stdout` and `$stderr`, which keeps the script's line numbers.
- **Out of order broadcasts**: Action Cable's async adapter delivers on a
  thread pool, so broadcasts can arrive out of order (a reply's last
  streamed state after its final one, say). Each broadcast element carries
  `data-version` (`ApplicationRecord#broadcast_version`, its `updated_at` in
  microseconds, or a message's latest with its tool calls'), and
  `application.js` drops a stream render older than what's on the page.
- **Input**: `chats/_composer`, with `composer_controller.js` (grows, Enter
  sends, Shift+Enter or a touch screen's Enter is a new line). Send and Stop
  are both there, and CSS shows Stop beside Send while `chats/_status` says
  `generating`, when Send queues. Forms the page sends with Turbo (a message, approve, reject,
  stop, the model and Auto) get an empty Turbo Stream back
  (`ChatScoped#done`), since the broadcasts bring the change, so a draft
  isn't lost. A page that subscribes while the model's working fetches the
  chat once, in case it missed a broadcast.
- **`/name`**: a message starting with a skill's name activates it before
  the model replies (`ChatReply#activate_typed_skill`), as an assistant
  message with a done `activate_skill` call, which the model reads as its
  own call. An unknown name is just text. A Claude chat's session can't be
  given a call the model didn't make, so the skill goes in my message
  instead, and the page shows the same call.
- **Dashboard**: a project row is marked `● rbbot` while one of its active
  chats is generating and `? rbbot` while one waits on me
  (`Chat.busy_by_project`, one query per host card).

### Claude

Claude's models, on my own subscriptions, reached through Claude Code's
`claude -p` with rbbot's tools served over MCP, are in
[claude_too.md](claude_too.md), with their own "As built". What changed
here for them:

- **A Claude server** is a config directory signed in with `claude auth
  login`, checked with `claude auth status`, with Opus and Sonnet as its
  models, and its account and usage limits on its page.
- **`ClaudeReply < ChatReply`** replies for a Claude model, rather than
  RubyLLM. Claude Code runs the loop, and keeps the conversation in its
  session, which the chat keeps and the next reply resumes. The stream is
  recorded as the same `Message` and `ToolCall` records, with rbbot's tool
  names, so a chat can move between Claude and other models.
- **`Rbbot::McpServer`** and `bin/rbbot-mcp-bridge` give `claude` rbbot's
  tools, through the same `Rbbot::Tools.call` and `Rbbot::Context`.
- **Effort**: a Claude chat picks one beside the model (`chats.effort`,
  medium unless I change it), shown only while the model's a Claude one.
- **The API-equivalent cost** of each Claude reply is kept on its last
  message (`api_cost_usd`), for what the subscription saves, and not shown.
- **Approval waits in the reply's thread**, inside the MCP call, where
  RubyLLM's ends and is run again. So a waiting Claude reply holds a job
  thread, which is why the pools grew, and a restart interrupts it.
- **Compaction**: Claude Code's own is switched off, and overbee compacts a
  Claude chat as it does any other (see Auto-compaction, under The chat).
  Compacting leaves the session for a new one.

### Connectors

MCP servers' tools in rbbot's chats, configured once on the Connectors
page, are in [mcp.md](../ongoing/mcp.md), with its own "As built". What changed here
for them:

- **`Rbbot::Tools.available`** adds the chat's connectors' tools
  (`Rbbot::ConnectorTool`, one class, many instances, so `Tool#name` and
  `#concurrent?` come from the instance) to rbbot's own, so RubyLLM's
  chats and Claude's both get them.
- **`:connector` approvals** are asked even on auto-run
  (`Rbbot::Context::ASKED_ON_AUTO`), unless the tool's on Allow.
- **The system prompt** gets a Connectors section, naming each
  connector's tools and what its server says to models.

### The CLI

The terminal interface, `rbbot`, is in [rbbot-cli.md](rbbot-cli.md), with
its own "As built". What changed here for it:

- **Slugs**: every chat has one from its title, and every model one from
  its id (`Slug`), editable on the Models page.
- **The default model**, starred on the Models page, which a new chat
  starts on, on the web too (`LlmModel.default`, in place of the last
  chat's model).
- **`Rbbot::SystemPrompt`** builds the instructions and the tools, which
  `ChatReply` sends, and `rbbot --system-prompt` shows piece by piece.
  rbbot's own instructions are in `lib/rbbot/instructions.md.erb`, ERB
  rendered for the chat (`Rbbot::Prompt`), which names tools as the model
  knows them and can keep a part to some models.
- **A chat's records are broadcast as JSON too**, on `ChatChannel`, from
  the same places as the page's Turbo Streams (`ChatPayload`).

## Later

- A running cost per chat, from the prices OpenRouter's catalog gives (see
  OpenRouter).
- A sandbox for scripts, with bubblewrap (see Safety).
- `allowed-tools` letting a skill's scripts skip approval.
- A shared library of helpers scripts can `require` (see Search). Ruby
  extensions are the start of one, loaded into every script rather than
  required, and written by hand rather than gathered from scripts.

## Open questions

Decisions made along the way, to revisit:

- **The probe's environment is kept for the life of a chat**, so its date,
  git branch and status are from the first reply. Re-probe each reply, or
  just put the time in the prompt?
- **Auto is per chat and takes effect at once**, with no confirmation. It
  could ask, or show more than a toggle when it's on.
- **Changing a server's URL keeps its key**, which then goes to the new URL.
  Clear the key when the URL's host changes?
- **A restart interrupts replies, and leaves waiting chats waiting**, but
  a Claude chat's, which is interrupted. An interrupted reply isn't
  resumed; I send a message to go on. Resuming would mean running a round
  again whose script may have half run.
- **Images in replies are links.** Inline images could come back for
  `data:` URIs, or behind a click.
- **The Terminal link** from another site goes to the project page, rather
  than starting a session. tproj's launch was always safe, as the socket
  checks the origin.
- **Tool rounds aren't capped**, and I watch for a model that loops. Bad
  calls are capped at 3 in a row, a guess.
- **A pinned OpenRouter model shows its providers' highest price**, and its
  longest context. OpenRouter picks among them by its own routing, so
  either end of the price may be what's paid. Show the range?
- **Zero retention is chosen as a provider filter**, and also sent with the
  models added then. It could be a checkbox of its own beside Add.
- **OpenRouter's catalog is replaced whole on each refresh**, about 470
  requests. Nothing refreshes it on a schedule.
- **No CSP.** Replies' HTML is sanitized and their links' schemes checked,
  and that's what stands between a model and the page. Their images and
  players fetch whatever http(s) URL the model wrote.
