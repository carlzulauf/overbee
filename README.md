# Overbee

Web terminals for tmux. Lists, attaches to and creates tmux sessions on nax and
other tailnet machines, launches `tproj` projects, and signs in through underbee.

Machines are kept in the database, and added, disabled and deleted on the
dashboard. A new database starts with the machine overbee runs on. A machine
over SSH needs only nix: overbee copies what it runs there with `nix copy`
the first time, rbbot-ruby (a ruby with tproj) and the editor. tproj is a
copy, in `vendor/tproj`, and reads each machine's own `~/.config/tproj.yml`.

The dashboard lists each machine's projects. A project is a directory on a
machine: a `tproj` project, or a tmux session that matches none, named after
the session. It's active when it has a session. Each machine lists every
active project, then the inactive ones last opened, then launchable `tproj`
projects picked at random for the day, up to 5, with the rest folded away
below. A project opens on its own page, which is rbbot's home, or in its
terminal or editor, as the account menu's **Projects open in** chooses for
each device. Its menu opens any of them (launching a `tproj` project that
isn't running for its terminal), or kills its session. The terminal's menu goes on to its project's
editor and rbbot.

## Editor

A project's menu opens its directory in a browser VS Code, which overbee
starts and proxies under `/editors/<host>`, behind its own sign in. It fills
the page. The buttons beside VS Code's icon, or the `Overbee:` commands
(Ctrl+Shift+P), go back to the dashboard, to the project's rbbot or terminal,
or exit. Another button, or a double click on the title bar, toggles full
screen. Exiting goes back too, and stops that machine's editor server, along
with any other editor open on that machine.

The editor is openvscode-server with the extensions of the VSCodium set up in
dotbox, built by `editor/default.nix` into one read-only store path, and
the editor's default settings are in `editor/settings.json`, from dotbox's.
Overbee adds its light, dark or auto theme, and every folder is trusted,
without asking. ruby-lsp runs ruby in the environment dotbox's
`ruby_lsp_activate` gives the project (its direnv), through dotbox's
`ruby_lsp_env`, which works from fish or the `/bin/sh` ruby-lsp sometimes
starts with.

There's one server per machine, left running across overbee restarts. A
window that loses its connection keeps its session on the server for 24
hours, and the server stops itself 5 minutes after its last window's session
has gone. An editor left open past that asks to be reloaded, and its
reconnecting starts the server again. On an SSH machine, overbee copies the
store path there with `nix copy` the first time (the machine fetches what it
can from cache.nixos.org, and needs to trust the user to add the rest), keeps
it with a GC root in `~/.cache/overbee`, starts it on a socket in
`$XDG_RUNTIME_DIR/overbee`, and reaches it through an `ssh -L` tunnel. Its own
settings and state are kept in `~/.openvscode-server` on each machine.
Webviews, like the Markdown preview, need a secure context, which
`http://nax:3336` isn't.

## Context

The settings page's Context section turns rbbot's skills, extensions and
tools on and off, for every chat from its next reply. Skills are listed with
where they load from, and are turned off by name. The server's own skills
are in overbee's `lib/rbbot/skills`, `~/.agents/skills` and
`~/.config/overbee/skills` (under `XDG_CONFIG_HOME`), on the machine running
the server, whichever host a chat's on. A project's are in its
`.agents/skills`, `.overbee/skills` and `.rbbot/skills`, on its host, as
found by recent chats. Later directories win, by name. Extensions are the files in
`lib/rbbot/ext`, and tools those in `lib/rbbot/tools`. Only what's off is
kept (`ContextToggle`), so anything new is on. **Preview Context** shows
what a new chat in a project would give the model, piece by piece with
sizes, as `rbbot --system-prompt` does.

## Keyboard shortcuts

Every page takes keyboard shortcuts, and holding `?` for a second (outside a
text field) lists them. The settings page rebinds each one, by pressing the
keys, separately for a browser and for the desktop app, and keeps them for me.
A browser keeps some keys for itself, like Ctrl+W, Ctrl+Tab and F11, which
only the desktop app can use.

## Desktop app

`nix run .#desktop` (Linux) opens overbee in an Electron window of Chromium
tabs, `desktop/main.js`: `OVERBEE_URL` or `--url`, or else this machine's
own overbee. When nothing answers on `127.0.0.1:3337`, it starts the server it
was packaged with, `packages.overbee`, which needs no checkout, or a
checkout's `bin/native` when `OVERBEE_ROOT` names one. It stops that server
when it quits, or dies (a server it found running is left alone). tmux
sessions it started go on, in their own systemd scopes. The server's log is
`~/.local/state/overbee-desktop/server.log`. It's one instance: launching it
again brings up the window it has.

The server runs the `native` environment (`bin/server`): as fast as
production, but with no sign in, as in development. The package keeps its
database and secret in `~/.local/share/overbee`, built from the store with
its gems and bootsnap's cache, and a checkout's `bin/native` keeps them in
`storage/native.sqlite3` and `tmp/native_secret.txt`. So it answers only this machine, and
nothing that came through a proxy, and stops if it's bound anywhere but
loopback. The rbbot CLI asks an overbee in either without a token
(`rbbot --host http://localhost:3337`), as `/api` says it needs no sign in. The strip along the top, overbee's
`/desktop/tabs`, has a tab for each open project, with its tools' pill:
each tool keeps a tab of its own, so switching leaves a terminal or editor as
it was, and the tools' own pills are left out of their pages. A project's name,
or a home tab, drags its tab along the strip. The strip stays in full screen.
Its empty space moves the window, and a double click maximizes it.
The window takes the desktop shortcuts (Ctrl+T, Ctrl+W, Ctrl+Tab, Alt+1–9,
Ctrl+= and Ctrl+- to zoom every tab but not the strip, F11 for full screen...) before any page
sees them. The system's own shortcuts stay the system's, full screen too, as
in a browser or VS Code. Its sign-in, open tabs and zoom are
kept in `~/.local/share/overbee-desktop` (Chromium's profile is its `chromium/`)
and `~/.local/state/overbee-desktop`. It runs on Wayland natively when there's a
Wayland display, and the server it starts gets none of Chromium's open files.

## Models

The account menu's **Models** page (`/models`) keeps the model servers rbbot
chats through. **Add Ollama/OpenAI** takes anything with an OpenAI-compatible
API, like an Ollama (`http://frix:11434/v1`) or DwarfStar, with an optional
API key, which is encrypted and never shown again. A server is only added
once it lists its models, all disabled until switched on for the chat's model
picker. Refresh adds new ones, also disabled, and marks the ones gone as
missing.

**Add OpenRouter** asks only for an API key. Its catalog of models and
providers is fetched in the background, and its page lists Allowed Providers
(filtered by headquarters, data retention and name) beside Allowed Models
(filtered by name and context length, ordered by name or output price).
Choosing providers narrows the models to those they offer, and Add configures
the chosen models with those providers pinned, so OpenRouter sends requests
for them to those providers alone. A model can be configured more than once,
with different providers.

**Add Claude** takes a Claude subscription, by the config directory `claude
auth login` signed in; its models are Opus, Sonnet and Haiku (a server added
before Haiku gets it on Refresh).

The **Chat models** card, below the servers, picks the **default** a new chat
starts on (with none, the last chat's model), and the **summarizer**, which
titles chats. The summarizer can be any model still there, enabled for
chats or not. With none, a chat's title is cut from its first message.

## Chat titles

A chat's title starts as its first message, cut, and the summarizer then
writes one from the whole chat (every message, without thinking or tool
calls), starting with an emoji, so a written title stands out. `/compact`
writes one too, with its summary, and the chat's ⋮ menu has **Regenerate**
beside its title and slug. The slug, which `rbbot --resume` takes, is made
from the title each time, and the slugs a chat had before still find it.

A title or slug saved by hand in the ⋮ menu is custom, and kept from then
on, though the other is still written; saved blank, it's written again.
`bin/rails chat:summarize` writes every active chat's title and slug again,
but what's custom, each time it's run.

## rbbot

A project's page starts a chat with rbbot in its directory, with one of the
enabled models. The model works by writing Ruby, which runs on the project's
machine once I've approved it (Run, or Reject with a reason), or straight away
with Auto on. It runs with the project's ruby: in a project with a flake (in
its directory, or at its git root), in the flake's dev shell, so
`system("rails", "db:migrate")` works as it would there; otherwise with the
machine's ruby. rbbot-ruby stands in where there's none. Replies stream in, and go on with the tab closed; Stop ends one,
and kills a running script. Each tool call is a block in the reply, with the
script, the linter's corrections and the output, which streams while it runs;
the Tools toggle hides them, all but those waiting on me. Typing `/name` loads
a skill. The sidebar searches the project's chats and their scripts, and lists
the active chats and the archive. Every script is kept.

A chat's ⋮ menu exports it to a file, which a project's new chat page
imports (**Import chat**) into that project, on this overbee or another.
**Send to machine…** scans the enabled machines for overbees: each one
running, by its port (3335 development, 3336 production, 3337 native), and,
on a machine with none running, the overbee checkout there, in the
environment whose database was last written. Send copies the chat to the
same project there, its directory carried over under home. To a running
overbee, it posts the chat to `/api/chat_imports`, through an `ssh -L`
tunnel to an SSH machine, signed in by the transfer token kept in
`~/.local/state/overbee/transfer-token` there, which it reads over SSH. To
one that isn't running, it adds the chat with `bin/rails runner` in the
checkout. The copy has a model of the same slug there, or else the default,
and starts a new Claude session with the chat's history. The original stays
as it is.

A new chat starts on the default model, starred on the Models page, where
each model also has a slug, which the CLI picks it by.

### The CLI

`rbbot` is the same chats in a terminal (see
[doc/rbbot-cli.md](doc/rbbot-cli.md)): started in a project's directory, a
new chat there, which shows up on the project's page as it streams, or
`rbbot --resume <slug>` to carry on one from the web, whose ⋮ menu has the
command to copy. Both can have a chat open at once. Tool calls are a line
each, and Ctrl+O shows them whole; Enter runs a call waiting on me, Esc
rejects it (or stops the model), and Ctrl+C twice leaves, with the reply
going on. tmux keeps the scrollback.

```sh
rbbot --list [--all]       # this project's chats, or every project's, by slug
rbbot --list-models        # the models, by slug, the default starred
rbbot --model SLUG         # a new chat, or a resumed one, on another model
rbbot --system-prompt      # what a new chat here gives the model, piece by piece, with sizes
rbbot --host http://nax:3336 --login   # another overbee, signed in by approving a code in the browser
```

It talks to `https://overbee.mrks.io` unless `--host` or `RBBOT_HOST` says
otherwise, and keeps a token for each in `~/.config/rbbot/credentials.json`,
listed under **CLI sign-ins** in the account menu, where each can be
revoked.

It's a gem of its own in `rbbot-cli/`, with its own lock, which overbee's
flake builds as `packages.rbbot` (`nix run .#rbbot`), and dotbox puts on
every machine. In development, `bin/rbbot` runs it under its own bundle;
`bin/rbbot-cli-lock` changes its gems, writing `gemset.nix` from the lock
with bundix; and its specs run in `rbbot-cli/` with `bundle exec rspec`, or
`nix flake check`.

## Development

```sh
# in underbee
bin/register-oauth-app "Overbee (development)" http://localhost:3335
# put the printed id and secret in .env as UNDERBEE_CLIENT_ID and UNDERBEE_CLIENT_SECRET
bin/rails db:prepare
bin/dev    # http://localhost:3335
```

For LAN or tailnet access in development, run both apps with `-b 0.0.0.0`, and
set `OIDC_ISSUER` in underbee, and `UNDERBEE_ISSUER` and `OVERBEE_URL` in overbee,
to the machine's address.

`bundle exec rspec` runs the tests. `emulators/README.md` describes how terminal
emulators plug in.

`bin/rails bench` runs the benchmarks: boot and a native server's start, with
bootsnap warm, cold and off, the pages, and rbbot's Markdown, lint and script
runs. Each group runs alone too (`bin/rails -T bench`). `BENCH_JSON=run.json`
saves a run, and `bin/rails 'bench:compare[a.json,b.json]'` compares two.
They use a database of their own, so they don't touch development's or
native's.

## Production

`bin/deploy` pushes to origin, then builds and restarts the `overbee` user service
on nax. `config/master.key` is copied to nax by hand, once. It serves
`https://overbee.mrks.io`, proxied by dokku on blyt, and `http://nax:3336` on the
tailnet. `journalctl --user -u overbee -f` on nax follows its log.
