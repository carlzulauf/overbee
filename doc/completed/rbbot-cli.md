# rbbot CLI

A terminal interface to rbbot's chats, beside the web one. A chat is a
session in both: one started on a project's page can be resumed in a
terminal, and one started in a terminal shows up in the project's sidebar,
streaming as it goes. Both can have the same chat open at once.

It's a package of its own, from overbee's flake, which dotbox puts on every
machine's PATH as `rbbot`, so it can be started in any project, and talks to
`https://overbee.mrks.io` unless told otherwise.

```sh
rbbot                              # a new session in this directory's project, on the default model
rbbot --model qwen3.6-35b          # ...on another model
rbbot --list                       # this project's chats that aren't archived, by slug
rbbot --list --all                 # every project's
rbbot --resume lint-the-pipelines  # carries a chat on, on the model it last used
rbbot --list-models                # the models, by slug, with what's known about them
rbbot --system-prompt              # what a new session here would give the model, piece by piece, with sizes
rbbot --host http://nax:3336       # any of these, against another overbee
rbbot --login / --logout           # sign in again, or out, at that overbee
```

Status: built on branch `rbbot-cli`, ready to merge; dotbox's half waits on that (see As built).

## Progress

- [x] 1. Slugs and the default model, on the web too
- [x] 2. CLI sign in
- [x] 3. The API and the chat channel's events
- [x] 4. The CLI's package and commands: `--login`, `--logout`, `--list`, `--list-models`
- [x] 5. `--system-prompt`: `Rbbot::SystemPrompt`, its endpoint, and the view
- [x] 6. The session: output, input, keys, tool calls, approval
- [x] 7. Resume, reconnecting, and the web and terminal together, by hand (on frix in development; nax once deployed)
- [x] 8. dotbox: overbee's flake as an input, `rbbot` on every machine (on dotbox's `rbbot-cli` branch, to lock once this is merged)
- [x] 9. Docs: README, and `doc/rbbot.md`'s "As built"

## Core concept

- **The CLI is a client of overbee's server**, not a second rbbot. Replies
  run where they do now, in Puma's `ChatReplyJob`s, and the CLI sends
  messages, decisions and Stop through a small JSON API, and follows the
  chat over Action Cable. So the web and the CLI see the same chat in the
  same state, and closing either leaves a reply running, as closing a tab
  does today.
- **Installed on its own.** Being only a client, it needs none of
  overbee's Rails, database or gems: a few Ruby files and a handful of
  small gems, at exactly its lock's versions, built once by Nix on a build
  host and copied to every machine, which then needs no network or
  compiler to run it.
- **An overbee is a `--host`**, `https://overbee.mrks.io` by default, and
  the CLI keeps a sign-in for each it's used with.
- **Slugs**: every chat and every model has one, unique, short and safe to
  type in a shell. A chat's comes from its title, a model's from its id.
- **A new session** goes to the project of the directory it's started in,
  on the default model unless `--model` names another. **A resumed one**
  carries on with the model it last used.
- **No scrollback of its own.** The CLI writes to the terminal as a REPL
  does, never in the alternate screen, and leaves scrolling back to tmux.
  Only the bottom of the screen (what's streaming, the status line and the
  input) is ever redrawn.
- **Tool calls**, `execute_ruby`'s above all, are hidden and shown with
  Ctrl+O, and syntax highlighted.
- **Ctrl+C twice quickly** exits.

## Decisions

- **A thin client over the server, not Rails in the CLI's process.** Booting
  Rails in the CLI and running replies there would mean the web couldn't see
  them (Action Cable's `async` adapter is in Puma's process), Stop on the web
  couldn't reach them (`ChatReply` keeps running replies by chat id, in
  process), the CLI would only work on nax, where the database is, and
  closing it would kill the reply. Over the server, none of that comes up.
- **Action Cable for events, not server-sent events.** A cable doesn't hold
  one of Puma's threads, as an SSE response would for as long as the CLI is
  open. The CLI speaks Action Cable's JSON protocol with `websocket-driver`,
  which overbee already has, as a client.
- **Events are JSON, not the Turbo Streams the page gets.** The page's
  broadcasts are rendered HTML. The chat's records are broadcast again as
  JSON on a channel of their own, from the same places, by one serializer
  the API shares.
- **The CLI is a gem, `rbbot-cli`, in overbee's repo at `rbbot-cli/`**, as
  Rails keeps its gems beside each other in one repo. It has its own
  gemspec, version (`RbbotCli::VERSION`), `exe/rbbot`, `lib/rbbot_cli/`,
  specs, Gemfile and lock, and no Rails or ActiveSupport, so it starts in a
  moment and installs anywhere. Its gems are `websocket-driver`, `rouge`,
  `unicode-display_width`, and `kramdown` with `kramdown-parser-gfm`, and
  rspec for its specs. It isn't published to RubyGems, since only overbee
  talks its API.
- **Its lock is the one source of versions**, for development and the
  package alike, so what's tested is what's installed, and it can take
  gems as new as RubyGems has (Rouge 5.1, where nixpkgs has 3.30).
  Overbee's Gemfile doesn't take the gem by path, which would resolve its
  gems a second time, into overbee's lock, maybe at other versions.
- **Nix builds it with `bundlerApp`**, from the gem's Gemfile, lock and a
  `gemset.nix` that `bundix` writes from the lock, with `exes = [ "rbbot"
  ]`, so only `rbbot` goes on the PATH and its gems stay out of everyone
  else's way. Each gem is fetched by its hash and built in the store, so
  the build is the same on any machine, and dotbox's `bin/install_nix
  --nax` builds it once on nax and copies it with the rest of the system.
  No machine fetches from RubyGems or compiles anything when `rbbot` runs.
- **`gemset.nix` is kept in step with the lock** by `bin/rbbot-cli-lock`,
  which runs `bundle lock` (or `bundle update`, given gems) in
  `rbbot-cli/`, then `bundix`, so the two are never changed apart. A spec
  fails when a gem in the lock is missing from `gemset.nix`, or at another
  version. The lock's platforms are `ruby` and `x86_64-linux`, and none of
  its gems ship builds per platform, so bundix's taking the `ruby` gem of
  each is no loss.
- **Development uses overbee's dev shell**, which is the same Ruby
  (`ruby_4_0`) the package is built with, and gets `bundix`. In
  `rbbot-cli/`, `bundle install` and `bundle exec rspec`, as for any gem,
  into overbee's `BUNDLE_PATH`, which bundler shares between the two
  Gemfiles. Overbee's `bin/rbbot` runs `rbbot-cli/exe/rbbot` with
  `BUNDLE_GEMFILE` set to the gem's Gemfile, outside overbee's bundle.
- **kramdown for Markdown, not the web's Commonmarker.** Commonmarker 2 is a
  Rust extension (through `rb_sys`), which `bundlerApp` would have to build
  with Cargo and a `gemConfig` of its own. kramdown is plain Ruby and reads
  GitHub's Markdown well enough for a terminal. A reply may render a little
  differently than on the web, in corners like nested lists.
- **`--host` is an overbee server**, though overbee calls its
  machines hosts. Overriding which machine a session is on, which rarely
  matters, is `--machine`.
- **The API is versioned.** The CLI is installed apart from the server and
  updated when dotbox's lock is, so `GET /api` gives the API's version and
  the oldest CLI it takes, the CLI sends its version, and one too old, or
  too new, says so and stops, rather than half working.
- **Its own line editor**, in raw mode with `io/console`, not Reline. The
  input stays at the bottom while a reply streams above it, and Ctrl+O,
  Ctrl+C and Esc have to work whatever's typed, which Reline's blocking
  `readline` and key bindings don't allow.
- **The draft is kept while the model works**, but not sent: Enter does
  nothing until the chat is idle, as the web's Send is Stop while the model
  works.
- **Leaving doesn't stop anything.** Ctrl+C twice exits the CLI, and the
  reply, or a call waiting on approval, goes on as with a closed tab. Esc is
  Stop.

## The pieces

### Chat slugs

- `chats.slug`, unique across every project, archived chats' included, and
  never changed once given.
- Made from the title when the chat gets one, from its first message: the
  title's first words, lowercased, ASCII letters and digits only, joined by
  `-`, up to 6 words or 40 characters (`Lint the pipelines' errors in CI and
  fix them` is `lint-the-pipelines-errors-in-ci` cut to six words). Taken already,
  it gets `-2`, `-3` and so on. A title with no such words (all emoji, say)
  is `chat-<id>`.
- A chat is created with its first message, on the web and in the CLI, so
  every chat has a slug. A migration gives existing chats theirs, oldest
  first.
- Shown on the web in the chat's ⋮ menu, as **Resume in a terminal**:
  `rbbot --resume lint-the-pipelines`, with a button to copy it.

### Model slugs

- `llm_models.slug`, unique, given when the model is created (disabled ones
  too, so enabling one never needs a name made up then), and kept if the
  server renames it.
- Made from the model's id: the part after its last `/`, lowercased, with
  anything but letters, digits, `.` and `-` made a `-`, runs of them
  squeezed (`deepseek/deepseek-v4.1-flash` is `deepseek-v4.1-flash`,
  `qwen3.6:35b` is `qwen3.6-35b`). An OpenRouter model's pinned providers
  follow, then `zdr` for zero retention
  (`deepseek-v4.1-flash-deepinfra-together`). Taken already, the server's
  name is added (`qwen3.6-35b-frix`), then a number. Claude's models, once
  `claude_too.md` is built, come out as their ids, with the work account's
  server name added to its own.
- Editable on the Models page, where a model's context length is set by
  hand (`llm_models#update`), checked for the same characters and
  uniqueness.

### The default model

- `llm_models.default_model`, true on at most one, by a partial unique
  index. Picked in the Models page's **Chat models** card, below the
  servers, from the enabled models (it was a star beside each model's
  toggle at first).
- **A new chat starts on it, on the web and in the CLI.** `Chat.last_model`
  becomes `LlmModel.default`: the starred model, if it's pickable, or else
  the last one used, as now, or else the first that can be picked. The
  web's picker starts there, and a model picked in it is still the chat's
  own from then on.

### Signing in

**Which overbee**: `--host`, or else `RBBOT_HOST`, or else
`https://overbee.mrks.io`. It's a URL, or a host and port alone, taken as
`https://` (`--host http://nax:3336` on the tailnet, `--host
http://localhost:3335` in development).

**Signing in** is by approving the CLI in the browser, so no secret is ever
pasted. It starts by itself the first time a command needs a host the CLI
has no token for, and again if the host turns the token away, and `--login`
starts it on purpose:

1. The CLI posts to the host's `/cli/logins` with the machine's hostname,
   and gets back a code (`ABCD-EFGH`), a secret to poll with, and a URL,
   which it prints, as an OSC 8 link.
2. I open it, signed in as usual. The page asks **Sign in rbbot on frix?**,
   with the code, which I check against the terminal's, and **Approve**.
3. The CLI polls every 2 seconds, for up to 10 minutes. Once approved, the
   poll returns a token, once, and the login is deleted. The command that
   needed it then carries on.

**Tokens are kept per host**, in `~/.config/rbbot/credentials.json`, mode
0600, keyed by the host's origin, each with when it was made and the
machine name it was made for:

```json
{
  "https://overbee.mrks.io": { "token": "…", "machine": "frix", "created_at": "2026-11-18T09:12:00Z" },
  "http://localhost:3335": { "token": "…", "machine": "frix", "created_at": "2026-11-18T10:40:00Z" }
}
```

`--logout` revokes the host's token (`DELETE /api/token`) and forgets it,
leaving the others. dotbox doesn't manage the file, so each machine signs
in once per host.

A token is a `CliToken`: the user, the machine's name, the token's SHA-256
(the token itself isn't kept), and `last_used_at`. The account menu's **CLI
sign-ins** lists them, each with **Revoke**. When underbee no longer lets me
in (a session's check comes back `:revoked`), my tokens go too. A token
can do what a signed-in browser can, which includes running scripts on
every host with Auto on, so it's kept as carefully as an SSH key.

### Where a new session goes

The CLI sends its hostname and working directory (resolved, with symlinks
followed):

- **The host** is the `Host` with that name (ignoring case), or whose SSH
  target is that machine, or the local one when it's the server's own
  hostname. `--machine NAME` overrides it. A machine overbee doesn't know
  is an error, listing the ones it does, and saying it can be added on the
  dashboard. So rbbot runs anywhere dotbox puts it, but a session's scripts
  only run on machines overbee reaches.
- **The project** is, of `HostProjects.for(host)`, the one whose directory
  is the working directory or the nearest one above it: tproj's, a
  session's or a record's. So rbbot in `app/models` is the repo's project,
  and its scripts run at the repo's root, as the web's would. With none, a
  new `Project` for the directory, keyed by its name (`unused_key`), as a
  session's project is. It's touched, as opening its page touches it.

`GET /api/project` resolves it without saving, so the CLI can show the
project in its status line, or fail, before anything's typed. The chat
itself is created with the first message, as on the web.

### The API

Under `/api`, as JSON, on `Api::BaseController` (`ActionController::API`),
which takes `Authorization: Bearer <token>` and nothing else. No cookies are
read, so there's nothing for CSRF to protect. Each action calls what the
web's controllers call (`Chat#ask!`, `#decide!`, `#stop!`):

| Route | Does |
| - | - |
| `GET /api` | The API's version, and the oldest CLI it takes |
| `DELETE /api/token` | Revokes the token it's called with |
| `GET /api/models` | The pickable models: slug, name, server, context length, prices, tools, default |
| `GET /api/project?machine=&directory=` | The project a new session would go to |
| `GET /api/chats?machine=&directory=` | That project's chats that aren't archived, most recent first; with `all=1`, every project's |
| `POST /api/chats` | A new chat: `machine`, `directory`, `model` (a slug, or the default), `auto_run`, `content` |
| `GET /api/system_prompt?machine=&directory=&model=` | What a new session there would give the model, by piece (see `--system-prompt`); with `chat=` a slug, that chat's |
| `GET /api/chats/:slug` | The chat with every message and tool call, scripts included, and what's queued |
| `PATCH /api/chats/:slug` | `model` and `auto_run`; also `archived: false` |
| `POST /api/chats/:slug/messages` | `content`; while the model's generating, it's queued instead (202, `queued_message`) |
| `DELETE /api/chats/:slug/queued_messages/:id` | Cancels a queued message, unless it's been sent |
| `POST /api/chats/:slug/stop` | Stop |
| `POST /api/chats/:slug/attachments` | `file`, as multipart form data: attaches it to the chat's project, and gives its id and the line for my message |
| `POST /api/project/attachments` | The same, before there's a chat, to the project of `machine` and `directory` |
| `POST /api/chats/:slug/tool_calls/:id/approve` | Run |
| `POST /api/chats/:slug/tool_calls/:id/reject` | Reject, with `reason` |

Errors are `{ "error": "..." }`, with what to do about it where there's
something: an unknown model's error names `rbbot --list-models`, a chat
whose model is gone names `--model`.

### Events

- **`ChatChannel`**, subscribed with a chat's slug, `stream_for chat`.
- **`ApplicationCable::Connection`** also takes a bearer token. A browser
  can't set a header on a WebSocket, so a cable with one comes from
  something other than a page, and the origin check, which is there for
  pages on other sites, is skipped for it. Without one, it's the session
  cookie and the origin, as now.
- **What's broadcast**, from the places the page's broadcasts come from,
  serialized by `ChatPayload`, which the API uses too:
  - `message`: a message whole, with its tool calls and their scripts, from
    `Message#broadcast_append` and `#broadcast_replace`. A reply streams as
    the same message sent again, at most every 0.25s.
  - `status`: the chat's status, error, model slug, Auto and the last reply's
    figures, from `Chat#broadcast_status`.
  - `queued`: every message I've queued, in order, whenever the queue
    changes, from `QueuedMessage`'s commits. Its version is when it was read.
  - `output`: a running call's id and the last 64 KB of its output, from
    `ToolCall#broadcast_live_output`.
- Each carries the record's `broadcast_version`, and the CLI drops one older
  than what it has, as `application.js` does, since the async adapter can
  deliver out of order.
- `ClaudeReply`, in `claude_too.md`, records through the same `Message` and
  `ToolCall` methods, so Claude's chats need nothing more.

### The session

```
❯ How many Ruby files are in app?                          ← my message

▸ execute_ruby  Dir.glob("app/**/*.rb").count   ✓ 0.2s     ← a hidden call

There are **412** Ruby files under `app`.                  ← the reply, as Markdown

╭─────────────────────────────────────────────────────────╮  ← redrawn region
│ message…                                                │
╰─────────────────────────────────────────────────────────╯
 overbee @nax · how-many-ruby-files · qwen3.6-35b · Auto · 41 tok/s · 12k / 128k
```

**Output.** What's above the input is written once, and scrolls into
tmux's history like any program's output. Below it, a region is redrawn in
place, with relative cursor moves: what's still streaming, then the input,
then the status line. A message's Markdown is parsed whole each time it
arrives, and its top-level blocks before the last are finished, so they're
written above and leave the region; the last stays in the region until the
next block starts or the message ends. A region taller than the screen
writes out its top lines, which the next update leaves alone.

**Rendering.** kramdown's GFM tree, to ANSI: headings bold, emphasis, inline
code coloured, lists and quotes indented, rules, tables aligned, links as
OSC 8 hyperlinks with the URL dimmed after them. What the web shows as
images, players and HTML is written as the model wrote it: an image as its
`![alt](url)`, dimmed and linked, inline HTML with its tags dimmed, and an
HTML block as its source lines, highlighted. Code blocks are highlighted
by Rouge, with `Rouge::Formatters::TerminalTruecolor` when `COLORTERM` says so, and
`Terminal256` otherwise, in Rouge's GitHub theme, light or dark by the
terminal's background (asked with OSC 11, which tmux answers, falling back
to dark, and overridden by `RBBOT_THEME`). Lines are wrapped to the width
by the CLI, for indentation, so a resize doesn't reflow what's written;
Ctrl+L writes it all again at the new width (see Ctrl+O). Output that
isn't a terminal gets no colour.

**Tool calls.** Each sits in the model's turn, where it happened:

- **Hidden**: one dim line, the tool and what the web's collapsed block
  says (`execute_ruby`'s first line, exit status and duration), with a
  spinner while it runs.
- **Shown**, in a box: for `execute_ruby`, the script highlighted as Ruby,
  the linter's corrections as a highlighted diff, and the output, streaming
  while it runs (its last lines, in the region, until it's done). For
  `edit_file` its diff; for `read_file` the file's lines, highlighted by
  `Rouge::Lexer.guess_by_filename`; for anything else, its arguments as
  highlighted JSON and its result as text.
- The model's thinking is shown and hidden with them, dimmed.
- **Ctrl+O** toggles between the two, for the whole chat, by writing it
  again: in tmux, `tmux clear-history` for the pane and a cleared screen,
  and elsewhere `\e[3J`, then every message from the start, from what the
  CLI already has. So tmux's history always matches what's chosen. The
  choice is kept in `~/.config/rbbot/settings.json`. It starts hidden.

**Approval.** A call waiting on me is always shown, whatever Ctrl+O says,
and the status line says **waiting on you**. Then:

- **Enter**, with nothing typed, runs it.
- **Esc** rejects it, with what's typed as the reason.
- **A message** typed and sent instead rejects it, as on the web.

Several waiting at once are taken in order. One decided on the web goes
from the terminal too, when its event comes.

**Input.** A box that grows with what's typed:

- Enter sends. While the model works, what's sent is queued, as on the
  web: shown dimmed above the input until the reply's done, when the queue
  goes as one message. **Up**, with nothing typed, takes the last queued
  message back into the input, cancelling it, to edit and send again.
  Alt+Enter, Ctrl+J, or Shift+Enter where tmux passes it
  (extended keys, `\e[13;2u`) is a new line, and a paste is taken whole
  (bracketed paste), newlines and all.
- Left, Right, Home, End, Ctrl+A, Ctrl+E, Ctrl+U, Ctrl+W, and Up and Down
  through lines, then through my earlier messages in the chat.
- Widths by `unicode-display_width`, so wide characters line up.
- `/name` goes to the server as it does from the web, which activates the
  skill. `/compact`, with any instructions after it, compacts the
  chat the same way (see rbbot.md), which the transcript shows as a rule,
  without the summary.
- The CLI's own commands are two, as the input's last line, so a skill
  named `attach` or `open` is only for the web: `/attach path` uploads a
  file from where the CLI runs to the project's attachments and puts the
  `[Attached: name (type, size), attachment:ID]` line in its place, for
  the model to read, and `/open ID` opens attachment ID's page in the
  browser (`xdg-open`, or `open` on macOS). An `attachment:ID` link or image
  in a reply is written as it is, its OSC 8 link going to that page, so
  Ctrl+click opens it too.

**Keys**, whatever's typed:

| Key | Does |
| - | - |
| Esc | Stop, while the model works; Reject, while a call waits |
| Ctrl+O | Hide or show tool calls and thinking |
| Ctrl+L | Write the chat again, at the terminal's width |
| Ctrl+C | Clear what's typed, and say Ctrl+C again exits |
| Ctrl+C twice, within a second | Exit, leaving the reply going |
| Ctrl+D, with nothing typed | Exit |

Esc is told apart from the start of an escape sequence by a 50ms wait.
tmux's `escape-time` adds its own, so it wants to be low (dotbox sets it).

**Leaving** prints `rbbot --resume <slug>` once the chat has one, and
puts the terminal back as it was (raw mode, bracketed paste and the
cursor), on an exception too.

**Status line**: the project and `@host`, the chat's slug once it has one,
the model's slug, Auto when it's on, the state (a spinner while the model
works, **waiting on you**, **reconnecting**, or the error a reply failed
with), and the last reply's rate and context, as the web shows them, with
the context's warning colour past 80%.

### Resuming

`rbbot --resume <slug>` fetches the chat, writes it from the start, and
subscribes. A reply still streaming, from the web or another terminal, is
picked up where it is. The model is the chat's own, its last used; with
`--model` it's switched first, as the web's picker does. A chat whose model
is gone says so, and names `--model`.

An archived chat asks whether to unarchive it, and goes no further without.
An unknown slug lists the nearest few.

### Connection

The cable reconnects on its own, backing off up to 10 seconds, with
**reconnecting** in the status line, then fetches the chat again, in case
it missed an event, as the page does when it subscribes mid-reply. A
restart of overbee interrupts its replies, which the CLI shows as the web
does.

### `--list` and `--list-models`

```
$ rbbot --list
overbee @nax
SLUG                  TITLE                         MODEL          LAST
lint-the-pipelines    Lint the pipeline's errors    qwen3.6-35b    3m ago   ●
how-many-ruby-files   How many Ruby files are in…   gemma4-12b     2h ago

$ rbbot --list --all
SLUG                  TITLE                         PROJECT        MODEL          LAST
lint-the-pipelines    Lint the pipeline's errors    overbee @nax   qwen3.6-35b    3m ago   ●
fix-the-flaky-host    Fix the flaky host spec       underbee @nax  deepseek-v4…   1d ago   ?
how-many-ruby-files   How many Ruby files are in…   overbee @nax   gemma4-12b     2h ago

$ rbbot --list-models
  SLUG                                    NAME                   SERVER       CONTEXT  IN     OUT    TOOLS
* qwen3.6-35b                             qwen3.6:35b            frix ollama  256k                   ✓
  gemma4-12b                              gemma4:12b             frix ollama  128k                   ✓
  deepseek-v4.1-flash-deepinfra-together  DeepSeek V4.1 Flash …  OpenRouter   1M       $0.27  $1.2   ✓
```

- `--list` is the current directory's project's chats that aren't
  archived (the project found as a new session's would be), most recent
  first, marked `●` while generating and `?` while waiting on me, as the
  dashboard marks them. A directory with no project, or a project with no
  chats, says so and suggests `--all`.
- `--all` makes it every project's, with a project column. `--resume`
  takes any chat's slug, wherever it's run, since the chat runs in its own
  project either way.
- `--list-models` is the pickable models (enabled, and not missing), by
  server, the default starred, prices in dollars per million tokens.
- Columns are cut to the terminal's width, the title or name first.
  Piped, they're tab separated, uncut, with no colour or marks but `*`.

### `--system-prompt`

Every request starts with the same block: rbbot's instructions, the
environment, the skill catalog, and each tool's name, description and
parameters, with a line in `execute_ruby`'s for each extension. On a small
local model that block is the floor every chat starts from, so it's worth
trimming by hand. `--system-prompt` prints it piece by piece, with each
piece's size and the file it comes from, and exits. A tool's JSON is
pretty printed for reading, but its size is the compact JSON's, as it's
sent. Trimming is then a loop: edit, run it again, compare. The settings
page's **Preview Context** shows the same, for a project picked there.

```
$ rbbot --system-prompt
── instructions · lib/rbbot/instructions.md · 1,139 chars · ~285 tokens
You are rbbot, an assistant that works on a computer by writing Ruby. …

── environment · lib/rbbot/probe.rb · 310 chars · ~80 tokens
## Environment
…
── tool execute_ruby · lib/rbbot/tools/execute_ruby.rb · 2,140 chars · ~535 tokens
{"name":"execute_ruby","description":"…","parameters":{…}}
…
overbee @nax · qwen3.6-35b, 256k context
PIECE                          CHARS  ~TOKENS  SOURCE
instructions                   1,139      285  lib/rbbot/instructions.md
environment                      310       80  lib/rbbot/probe.rb
skills                           520      130
  rbbot-docs                     140       35  lib/rbbot/skills/rbbot-docs
  …
tool execute_ruby              2,140      535  lib/rbbot/tools/execute_ruby.rb
  extension active_support       600      150  lib/rbbot/ext/active_support.rb
  extension faraday              420      105  lib/rbbot/ext/faraday.rb
tool activate_skill              610      150  lib/rbbot/tools/activate_skill.rb
…
total                         13,650    3,410  1.3% of 256k
```

- **It's what's sent.** One server object, `Rbbot::SystemPrompt`, builds
  the instructions and the tools for a context. `ChatReply` sends them
  through it, and so does `ClaudeReply`, which inherits `instructions` and
  hands the same tools to Claude Code over MCP. The endpoint returns that
  same object's pieces, so the view can't drift from the request. Each
  piece has a name, its text, its source (a file, or a skill's directory),
  and any pieces within it: the skills within the catalog, and the
  extensions within `execute_ruby`.
- **Where it's run decides it**, as for a new session: this directory's
  project and host. The host's environment is probed then and there, which
  records the probe as a `Script` with no chat, and the skills come from
  all three scopes. With `--resume <slug>` it shows that chat's prompt
  instead: its saved environment, with the user and project skills probed
  along with it, and the built-in skills as they are now. `--machine`
  and `--host` work as they do for a session.
- **Sizes.** Characters are exact. Tokens are an estimate, characters / 4,
  marked `~`, since no tokenizer is at hand for every server. The total is
  shown against the context length of the model given by `--model` (the
  default otherwise). The model doesn't change the content yet. With
  `--resume`, the chat's first reply's `input_tokens` also appears, as
  measured by the server, as a check on the estimate. That count is the
  whole prompt plus the first message.
- **Tools are shown as sent**: name, description, and parameters as JSON
  Schema, one compact JSON line each. Each provider wraps them a little
  differently (Chat Completions' `function`, Ollama's, and Claude Code's MCP
  list), and the counts leave that wrapping out.
- **Text as is.** Pieces aren't rendered as Markdown, since the model gets
  the raw text. On a terminal the headers are dim and the table is
  coloured. Piped, nothing is coloured and the table is tab separated.
  `--json` gives `{instructions, tools, pieces, model, context_length}`,
  with `instructions` exactly as sent, for diffing or tokenizing
  elsewhere.
- **Comparing.** `rbbot --system-prompt > before.txt`, then an edit, then
  `rbbot --system-prompt | diff before.txt -`. The environment's time and
  git status change between runs, and show up in the diff.
- **The quick loop is against development.** `bin/dev` reloads `app/` and
  `lib/rbbot/` on each request, and reads `lib/rbbot/ext/` and the
  built-in skills from disk each time, so
  `rbbot --host http://localhost:3000 --system-prompt` shows an edit at
  once. Against overbee.mrks.io, a change shows after `bin/deploy`. A skill
  in the server's `~/.agents/skills` or `~/.config/overbee/skills` shows at
  once, since they're scanned for each catalog, and one in a project's
  `.agents/skills`, `.overbee/skills` or `.rbbot/skills` shows in the next
  chat, since it's read from the host by its probe. The skills are the
  server's, so with `--host` they're that server's, not this machine's.
- **The instructions move to `lib/rbbot/instructions.md`**, out of
  `ChatReply::INSTRUCTIONS`. They're then a file to edit and diff on their
  own, read by `Rbbot::SystemPrompt` each time it's built.

The first pass will find duplication that's already there. The skill
catalog goes to the model three times: in the instructions' Skills section,
in `activate_skill`'s description, and as its `name` parameter's `enum`.
The rule to run commands with `system` or `Open3` and an argv array was in
the instructions, `execute_ruby`'s description, and `activate_skill`'s, and
has since been dropped.

## Installing

### The gem

```
rbbot-cli/
  rbbot-cli.gemspec     # the gems it needs, and exe/rbbot
  Gemfile               # gemspec, and rspec in a test group
  Gemfile.lock          # the versions, for development and the package
  gemset.nix            # bundix's, from the lock (bin/rbbot-cli-lock)
  exe/rbbot
  lib/rbbot_cli.rb
  lib/rbbot_cli/        # version, options, credentials, the API client, the cable,
                        # the renderer, the screen, the line editor, the session
  spec/
```

### Overbee's flake

Overbee's flake gets the package, built from the gem's directory alone, so
it pulls in none of overbee's own gems or the editor:

```nix
packages.rbbot = pkgs.bundlerApp {
  pname = "rbbot-cli";
  gemdir = ./rbbot-cli;   # Gemfile, Gemfile.lock and gemset.nix; the gem itself is a path source there
  exes = [ "rbbot" ];
  inherit ruby;           # ruby_4_0, as the dev shell's
  meta.mainProgram = "rbbot";
};
apps.rbbot = flake-utils.lib.mkApp { drv = self.packages.${system}.rbbot; };
# rbbot --version from the package, and the gem's specs in a bundlerEnv of
# the same lock with its test group
checks.rbbot = /* ... */;
```

The dev shell gets `pkgs.bundix`.

So `nix run git+ssh://git@mrks.io/overbee#rbbot` runs it without installing
anything, and `nix flake check` builds it and runs its specs.

### dotbox

The flake is an input in `~/projects/dotbox/nix/flake.nix`, following
dotbox's nixpkgs, and the package goes in `includes/defaults.nix` beside
`llm-agents`', so every machine has `rbbot` on its PATH:

```nix
# flake.nix
# rbbot's CLI (overbee's rbbot-cli), on every machine
overbee.url = "git+ssh://git@mrks.io/overbee";
overbee.inputs.nixpkgs.follows = "nixpkgs";
overbee.inputs.flake-utils.follows = "ds4/flake-utils";

# includes/defaults.nix
overbee.packages.${pkgs.stdenv.hostPlatform.system}.rbbot
```

`nix flake update overbee` in dotbox, then `bin/install_nix --nax`, builds
the new CLI on nax and installs it, gems and all, with no machine but nax
fetching them. The API's version check (see Decisions) catches a machine
that's fallen behind the server.

## Changes, by file

| Where | What |
| - | - |
| `db/migrate/` | `chats.slug` and `llm_models.slug` (unique, backfilled); `llm_models.default_model`; `cli_tokens`, `cli_logins` |
| `app/models/chat.rb` | The slug, made with the title; `Chat.last_model` gives way to `LlmModel.default` |
| `app/models/llm_model.rb` | The slug, `default_model`, `LlmModel.default` |
| `app/controllers/chats_controller.rb`, `chats/_new` | A new chat's picker starts on the default |
| `app/models/cli_token.rb`, `cli_login.rb` | New: tokens by digest; the device flow's logins |
| `app/models/chat_payload.rb` | New: a chat, message and tool call as JSON, for the API and the channel |
| `app/models/message.rb`, `tool_call.rb` | Their broadcasts also go to `ChatChannel` |
| `app/models/host.rb`, `host_projects.rb` | `Host.for_cli(hostname)`; the project for a directory, or one above it |
| `lib/rbbot/system_prompt.rb` | New: the instructions and tools for a context, by piece, with sources |
| `lib/rbbot/instructions.md` | New: `ChatReply::INSTRUCTIONS`, moved |
| `app/models/chat_reply.rb` | `instructions` and the tools come from `Rbbot::SystemPrompt` |
| `lib/rbbot/tools/execute_ruby.rb`, `lib/rbbot/extensions.rb` | The extensions' lines as pieces of their own, with their files |
| `app/controllers/api/system_prompts_controller.rb` | New |
| `app/channels/chat_channel.rb` | New |
| `app/channels/application_cable/connection.rb` | Bearer tokens |
| `app/controllers/api/` | New: `BaseController`, `ModelsController`, `ProjectsController`, `ChatsController`, `MessagesController`, `ToolCallsController` |
| `app/controllers/cli_logins_controller.rb`, `cli_tokens_controller.rb` | New: the device flow, and the sign-ins page |
| `app/controllers/application_controller.rb` | A revoked session takes the user's tokens with it |
| `app/views/`, `app/components/` | Resume in a terminal; the Models page's slugs and Default; CLI sign-ins |
| `config/routes.rb` | `/api`, `/cli/logins`, the sign-ins page |
| `rbbot-cli/` | New: the gem (see Installing) |
| `bin/rbbot`, `bin/rbbot-cli-lock` | New: the CLI under its own bundle, for development; the lock and `gemset.nix` made together |
| `flake.nix` | `packages.rbbot`, `apps.rbbot`, `checks.rbbot`; `bundix` in the dev shell |
| `README.md`, `doc/rbbot.md` | The CLI, and installing it |
| dotbox's `nix/flake.nix`, `nix/includes/defaults.nix` | Overbee as an input, and `rbbot` on every machine |

## Testing

- **Server**: request specs for the API (each route, the bearer, errors),
  the device flow (approve, expiry, a token returned once), slugs (from
  titles and ids, collisions, the backfill, the default), `Host.for_cli`
  and the project for a directory, and channel specs for the connection's
  bearer and `ChatChannel`'s events (`have_broadcasted_to`).
  `Rbbot::SystemPrompt`'s pieces join to exactly what a chat's request
  carries, checked against what `RubyLLM::TestHelper` captures for a
  scripted reply. Its sources exist, and the skills and extensions nest
  under their pieces. The endpoint covers a directory, a chat, and an
  unknown model.
- **The gem's own specs**, in `rbbot-cli/spec`, plain Ruby with no
  terminal or server, run in its own bundle and by the flake's check: the renderer
  from Markdown and tool calls to ANSI at a given width, both ways round of
  Ctrl+O; the live region's split of finished blocks as a message grows;
  the line editor's keys on a byte stream; versions dropping stale events;
  the tables; `--host`'s parsing, and credentials kept per host; the
  version check; and `gemset.nix` against the lock.
- **End to end**, in overbee's suite: `rbbot-cli/exe/rbbot`, under the
  gem's own bundle (`Bundler.with_unbundled_env`), in a PTY (`PTY.spawn`)
  against the test server, with replies scripted by `RubyLLM::TestHelper`, as the chat's
  specs script them. A new session, a message, a tool call approved with
  Enter, one rejected with Esc and a reason, Ctrl+O, Ctrl+C twice, a
  chat started through the API resumed with `--resume`, `--list` and
  `--all`, and a first command signing in by itself.
- **The package**: `nix flake check` builds it, runs `rbbot --version`,
  and runs the gem's specs against the store's build of its gems.
- **By hand**, in tmux on nax, against frix's Ollama: start in the terminal
  and carry on on the web, and the other way; both open at once, with Stop
  and an approval from each side; tmux's copy mode over a long chat; a
  resize and Ctrl+L; Ctrl+O on a chat with long outputs; overbee restarted
  mid-reply. Then from frix, with dotbox's `rbbot`, against
  `overbee.mrks.io`, signing in there for the first time, after
  `bin/install_nix --nax` built it on nax.

## Steps

1. **Slugs and the default model**: the migrations and backfill, the Models
   page's slugs and star, the web's new chat on the default, and Resume in
   a terminal in the chat's menu.
2. **CLI sign in**: `CliToken`, `CliLogin`, the approve page, the sign-ins
   page, revoking with underbee, and the cable's bearer.
3. **The API and events**: `ChatPayload`, the routes and their version,
   `ChatChannel`, and the broadcasts.
4. **The gem and its package**: `rbbot-cli/` with its gemspec, Gemfile,
   lock and `gemset.nix`, `bin/rbbot-cli-lock`, `bin/rbbot`, and the
   flake's `packages.rbbot`, check and `bundix`; then the commands,
   `--host`, `--login` (and signing in by itself), `--logout`, `--list`
   with `--all`, and `--list-models`, with credentials per host and
   errors, and no session yet.
5. **`--system-prompt`**: `Rbbot::SystemPrompt`, with `ChatReply` sending
   through it and the instructions moved to `lib/rbbot/instructions.md`,
   then the endpoint, the view, its table and `--json`. This needs no
   session, so it can be used to trim the prompt while the rest is built.
6. **The session**: the renderer, the live region, the line editor, the
   keys, tool calls and Ctrl+O, approval, and leaving.
7. **Resume and reconnecting**, then the web and terminal together, by hand
   on nax.
8. **dotbox**: overbee's flake as an input, and `rbbot` in
   `includes/defaults.nix`, then a rebuild of each machine.
9. **Docs**: README's rbbot section, with installing, and `doc/rbbot.md`'s "As built", with
   anything here that turned out otherwise.

## As built

Built as planned, but for these:

- **The package isn't a `bundlerApp`.** `bundlerApp` takes the app's
  executables from the gem's directory in the bundle, which a gem that's the
  lock's own path source (`gemspec` in its Gemfile) doesn't have. So
  `packages.rbbot` is a `bundlerEnv` of the lock's default group, from the
  same `gemset.nix`, and `exe/rbbot` wrapped with that env's Ruby, which has
  exactly those gems on its path and nothing else. Only `rbbot` goes on the
  PATH, as planned.
- **The check runs rspec from the gem path**, not its binstub, which runs
  `Bundler.setup` against a copy of the Gemfile without the gemspec beside
  it, and is given the spec files, which rspec doesn't find by its pattern
  that way.
- **websocket-driver has a C extension** (its frame masking), which Nix
  builds in the store like the rest. No gem in the lock ships builds per
  platform.
- **`--effort` and `--auto`** set a new chat's effort and Auto, or a
  resumed one's, beside `--model`.
- **Piped tables have no header**, so they `cut` and `awk` cleanly.
- **Signing in goes back to the page that needed it**, so an approve link
  opened signed out ends up approving, for the web too.
- **A tool's JSON is generated with `JSON.generate`**, not Rails'
  `to_json`, which escapes `>` and `&` for HTML, so the sizes are what's
  sent.
- **A region taller than the screen shows its bottom**, rather than
  writing out its top lines: they're written once they're final.
- **The default model landed on `main` first**, from this plan, with its
  star on the Models page (`DefaultModelComponent`). This branch builds on
  it: the starred model, then the last chat's, then the first, so a new
  chat starts where it did before until a model is starred.
- **Tried by hand on frix, in development, in tmux, against frix's
  Ollama**: a new session, approvals with Enter, a rejection with a reason
  by Esc, Stop by Esc, Ctrl+O both ways, Ctrl+L after a resize, Ctrl+C
  twice, `--resume` from another directory, a message sent from another
  client streaming in, and overbee restarted with the session open, which
  reconnected and carried on. Not yet on nax, nor against
  overbee.mrks.io, which needs this deployed.
- **No end-to-end spec in a PTY** against the test server yet. The gem's
  specs cover the renderer, the transcript's units, the screen's redraws,
  the keys and the line editor, and overbee's cover the API, the device
  flow, the channel and the system prompt.
- **dotbox's half is on dotbox's `rbbot-cli` branch**: overbee as an input
  and `rbbot` in `includes/defaults.nix`, built with dotbox's nixpkgs by
  overriding the input with this branch. It can't be locked until this is
  on overbee's `main`, which `git+ssh://git@mrks.io/overbee` fetches: then
  `nix flake update overbee` in dotbox, merge, and `bin/install_nix --nax`.
- **The token estimate runs low.** A Claude chat measured 4,012 tokens in
  its first reply where `--system-prompt` estimated 2,124, though Claude
  Code adds framing of its own there; see the open question.

## Later

- Switching the model and Auto mid-session, by key rather than flag.
- `--archive`, `--search`, and `--json` for the lists.
- Typing the next message while the model works, sent once it's done.
- Completing slugs and `/name` skills in the shell, and in the input.
- A leaner prompt per model, chosen on the Models page, for small local
  models: fewer tools, no extension lines, a shorter catalog. Once there
  is one, `--system-prompt --model` shows that model's.
- Exact token counts, from the model's own tokenizer where the server has
  one (llama.cpp's `/tokenize`), in place of the estimate.

## Open questions

- **The estimate is characters / 4**, which runs low for JSON and code,
  and a tool's schema is mostly JSON. Measured `input_tokens` from a
  chat's first reply would let the server learn the ratio per model,
  rather than leaving it fixed.
- **dotbox fetches overbee over SSH** (`git+ssh://git@mrks.io/overbee`),
  so a rebuild needs a key mrks.io takes, which a freshly installed machine
  may not have yet, and dotbox's public lock names the repo. A tarball of
  `rbbot-cli/` alone, served by overbee, or a public mirror of it, would
  avoid both.
- **Tokens don't ask underbee.** A session checks with underbee now and
  then, and a token only goes when a session's check finds me revoked. A
  token with no session left in use isn't checked at all.
- **Hidden tool calls leave a line each**, where the web hides them
  entirely. A reply that only called tools could fold into one line too.
- **A subdirectory is its repo's project**, and scripts run at the root.
  The model could be told the directory I was in.
- **Thinking goes with the tool calls**, hidden or shown. It could have a
  toggle of its own.
