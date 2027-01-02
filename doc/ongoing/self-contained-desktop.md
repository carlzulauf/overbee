# A self-contained desktop app

The goal: install overbee-desktop on a machine, start it, and have it run its
own overbee. There's no clone, no dev shell, and no ruby, tmux or anything
else for the machine to provide beyond nix itself. The package holds the
whole Rails app, with its gems already built when the package was built.
The desktop app starts the server as a child it tracks, and the server ends
when the app does.

Today the app does half of that. It starts and stops a server it owns
(`start_native`, its watchdog, `App.do_shutdown`), but the server comes from
a checkout (`OVERBEE_ROOT`, the current directory, or `~/projects/overbee`).
It runs `bin/native` in the checkout's dev shell, through direnv or
`nix develop`, with gems that `bundle install` built under
`~/.local/share/gems`. So a new machine needed the clone first.

Beyond the server, it's packaged as much like a normal nix application as it
can be, so it fits a nix workflow and could be released. Two things about it
aren't normal: it's a Rails app, and it ships a daemon (the editor) to other
machines.

Status: ongoing. Steps 1 to 7 are built, and the flake check covers them in a
sandbox with no tmux, tproj or ruby. SSH hosts get rbbot-ruby by `nix copy`,
and run scripts with it or their project's ruby. What's left is trying the
app on a fresh machine with no clone (step 8).

## Progress

- [x] 0. This plan
- [x] 1. Benchmark suite (`bin/rails bench`), run to decide bootsnap's fate: it stays
- [x] 2. tproj copied into the app and run on every host; the seeds gone
- [x] 3. Gem spike: the bundle built from the lock, offline, during the build
- [x] 4. The `overbee` package: the app, its bundle, CSS built, a read-only root, `overbee-server`
- [x] 5. Tools: tmux, the MCP bridge's ruby, git and diff, systemd-run
- [x] 6. rbbot scripts run in the project's flake, locally and over SSH
- [x] 7. Desktop: starts the packaged server, single instance, logs under XDG
- [ ] 8. A flake check that boots the packaged server (done, `checks.overbee`), and a fresh machine with no clone (by hand, to do)
- [x] 9. Docs: README, and this doc's "As built", under each step

## Decisions

- **Gems: one method for every gem, which is the dev shell's own:**
  `bundle install`, run offline in the build phase (see 3).
- **Bootsnap stays.** A warm cache saves 40% of boot (see 1), so the
  package builds its cache during the build.
- **Scripts run with the project's Ruby** (see 6), in this order:
  1. The flake in the project's directory, else at its git root.
  2. `rbbot-ruby`, if that flake's dev shell has no ruby.
  3. The host's `ruby`, if there's no flake.
  4. `rbbot-ruby`, if the host has no ruby.
- **tmux:** the machine's if it has one, else the package's. That applies to
  this machine only, since remote hosts always use their own.
- **nix isn't bundled.** Every supported machine has nix, and the editor's
  `nix copy` uses the machine's.
- **tproj is copied into the app** and run on `rbbot-ruby` on every host.
  Its source doesn't change often, and who really owns it gets decided
  later (see 2).
- **No seeds.** `config/hosts.yml`, `db/seeds.rb` and `Host.seed!` go.
  Each host's projects still come from its `tproj.yml`, when it has one.
- **Extension gems go into the project's gems** when the project's flake
  has its own ruby (see 6). `rbbot-ruby` comes with them.
- **Single instance app**, for now.
- **Data:** the packaged app starts with a fresh database under XDG. The
  checkout's databases (development, native) stay separate, and nothing is
  migrated across, since every machine has barely any data yet.

## 1. Benchmarks

A suite of rake tasks: `bin/rails bench` runs all of them, and
`bin/rails bench:<name>` runs one. They're meant to outlive this work, so
the rest of the app can use them too. Each case runs several times and
reports the median and p90. Results print as a table, and `BENCH_JSON=path`
saves them, so `bin/rails bench:compare[a.json,b.json]` can put two runs side
by side.

- **`bench:boot`**: fresh processes each time, since boot only happens once
  in a process.
  - `rails runner 'nil'` in development and in native. Native loads
    everything up front, as the package will.
  - Time from spawning `rails server` to the first 200 from `/up`, which is
    the desktop app's spinner.
  - Each of those with bootsnap's cache warm, with it cold (emptied first),
    and with `DISABLE_BOOTSNAP=1`.
- **`bench:requests`**: in process, against a seeded database of its own.
  - The dashboard, a project's page, the desktop tab strip, and a chat with
    a long history.
  - An asset served by Propshaft.
- **`bench:rbbot`**:
  - Rendering a long reply as Markdown (commonmarker and rouge).
  - Linting a script with Standard, both the first lint (rubocop's config
    load) and the ones after it.
  - A trivial script's round trip through `Rbbot::Runner` on this machine.
    This later times the project flake's overhead too (see 6).

**Bootsnap's verdict: it stays.** These are the first full run's medians,
on enix, at 9917fa0:

| Boot | bootsnap warm | cold | off |
|---|---|---|---|
| `rails runner nil`, development | 0.90s | 1.93s | 1.60s |
| `rails runner nil`, native | 1.53s | 3.04s | 2.55s |
| `rails server` to its first `/up`, native | 1.61s | 3.17s | 2.57s |

- **A warm cache saves about 0.7s of development's boot and 1s of
  native's,** about 40% of each.
- **A cold cache costs 0.3–0.6s more than having no bootsnap,** since
  bootsnap writes the cache as it goes.
- **So the package has to start warm.** It builds the cache during the
  build and runs it read-only, as planned. On the desktop app's spinner,
  that's 1.6s, not 2.6s.
- **To find out in the spike:** whether `bootsnap precompile` covers enough
  of the cache. Its load-path cache is built at run time. If it doesn't, the
  cache goes in `$XDG_CACHE_HOME/overbee`, and only the first launch after
  an install or upgrade runs cold.

**The run turned up two other things, outside this work:**

- **A chat with 200 messages takes 470ms to render in native,** and about
  2s in development. Every other page takes under 20ms.
- **rbbot's first lint in a process takes 0.8s in native,** even though
  native requires standard when it boots. After that it takes 18ms.
  `Rbbot::Lint.warm` exists, but nothing calls it at boot.

## 2. tproj and the seeds

**tproj.** Overbee lists a host's projects with `tproj --list --json`
(`Host#read_tproj_projects`), and launches them with `tproj <name>`
(`Host#launch_command`), on whatever tproj the host has on its `PATH`. tproj
is a Ruby script in dotbox (`home/.local/bin/tproj`, about 500 lines, only
the standard library). It reads `~/.config/tproj.yml`, then
`~/.config/tproj.<hostname>.yml`, and wraps tmux.

- **A copy lives in this repo** (say `lib/tproj/tproj`), with a note of the
  dotbox commit it came from. It's copied again by hand when dotbox's
  changes. dotbox keeps its own for now.
- **It runs on `rbbot-ruby` on every host** (see 6), so a host needs
  nothing but nix. Overbee sends the source as
  `<rbbot-ruby>/bin/ruby -e <source> -- <args>`, which works over `ssh -tt`
  too, where a launch's stdin is the terminal. tproj only needs the
  standard library, so it doesn't depend on the host's ruby.
- **The host's config still decides its projects.** tproj reads that host's
  `tproj.yml` and `tproj.<hostname>.yml`. A host with neither lists no
  projects, only its tmux sessions, and that's fine.
- **tmux, on this machine:** tproj's `PATH` has the directory of the tmux
  overbee chose (see 5), so a bare machine launches with the package's tmux.
- **Its features stay as they are,** distrobox and worktrees included.
  Distrobox projects stay unlaunchable from overbee, as today.

**The seeds.** `config/hosts.yml` lists the machines a new database starts
with: `Host.seed!` runs from `db/seeds.rb`, and the hosts migration copied
the file too. It names my machines, so it can't ship, and the desktop app
only needs this machine.

- `config/hosts.yml`, `db/seeds.rb` and `Host.seed!` go, along with their
  spec. The migration stops copying the file. A fresh database loads
  `schema.rb` rather than migrating, but the migration still has to work
  without the file.
- **This machine's host exists without a seed:** `Host.local` finds or
  creates the record with no ssh target, named after the hostname, when the
  dashboard first needs it. Remote hosts are added on the dashboard, as
  they are now.
- **The specs make their own hosts.** `spec/rails_helper.rb` currently
  relies on the two hosts seeded for test.
- **Existing databases (production on nax, development) keep their hosts.**
  Nothing about them changes.

### As built

- **tproj** is `vendor/tproj/tproj`, from dotbox at 86bddfc, with a README
  saying so. rbbot-ruby (see 6) carries it as `bin/tproj`, with its ruby in
  the shebang, so it's copied to a host with rbbot-ruby, and nothing is
  sent on the command line. `Host#tproj` is that, once rbbot-ruby is on
  the host, and the host's own `tproj` until then, or without a package.
- **The seeds are gone.** `Host.ensure_this_machine!` makes this machine,
  by its short hostname, when there are no hosts at all. The dashboard and
  the CLI's API call it, once a process has found hosts. Deleting this
  machine on the dashboard sticks unless every host goes. The hosts
  migration no longer copies anything, so it still works from scratch.

## 3. Gems: the dev shell's `bundle install`, in the build

In the dev shell, `bundle install` fetches each gem from RubyGems. It
compiles the gems that need compiling (puma, msgpack, json and so on) against
the shell's libraries, and installs precompiled platform gems (nokogiri,
sqlite3, prism, commonmarker) as they are. A nix build can do exactly that,
with one difference: the build has no network, so the gems are fetched
before it.

- **Fetching.** Every gem in `Gemfile.lock` has a sha256 under `CHECKSUMS`,
  which is the hash of its `.gem` file. Nix reads the lock when the flake is
  evaluated, with no generated file and no import-from-derivation. It then
  fetches each gem with `fetchurl`, using that hash, from
  `https://rubygems.org/gems/<name>-<version>[-<platform>].gem`. That covers
  the plain `ruby` builds, plus the platform builds for this system's
  architecture on glibc Linux.
- **Building.** A normal derivation puts the fetched gems in `vendor/cache`
  and runs `bundle install --local`, frozen and without the development and
  test groups. Its inputs are the dev shell's: ruby, pkg-config, sqlite and
  libyaml. Bundler picks the same platform gems and compiles the same
  extensions it does in the dev shell.
- **Updating a gem** is `bundle update` and a commit. No `gemset.nix` is
  regenerated, and no hash is updated by hand, because the lock carries them.
- **If a precompiled gem won't load** on a machine (they do in the dev shell
  on NixOS today), `autoPatchelfHook` fixes that one gem's install. It's
  still the same method.
- **The other options**, for the record:
  - Generating a `gemset.nix` with bundix and building with `bundlerEnv`, as
    `rbbot-cli` does, builds each gem as a nix derivation of its own. It
    doesn't handle platform gems well, and Rust's commonmarker would need a
    recipe of its own. It's nothing like the dev shell.
  - Running `bundle install` with network in a fixed-output derivation would
    need one hash for the whole set, updated by hand. Worse, a fixed-output
    derivation can't contain compiled extensions that point into the store.
- **Later:** `rbbot-cli` could use the same function and drop bundix and its
  `gemset.nix`.

### As built, by the spike

The method works as planned. It's `nix/bundle.nix` (`packages.gems`), used
by a spike `packages.overbee` (`nix/overbee.nix`, `nix/overbee-server.sh`).

- **Fetching:** 134 gems on x86_64, fetched by the lock's checksums. That's
  the plain builds plus five platform builds: commonmarker, nokogiri, prism,
  sqlite3 and tailwindcss-ruby.
- **Building:** `bundle install --local` runs offline in the sandbox. It
  compiles 13 extensions (puma, bootsnap, msgpack, json and so on) and
  installs the precompiled gems as they are. It takes about a minute.
- **Loading:** with `env -i`, every gem loads, Rust's commonmarker included,
  and nothing comes from outside the bundle and ruby. No precompiled gem
  needed `autoPatchelfHook`.
- **aarch64-linux:** it evaluates and picks the aarch64 platform gems, but
  it isn't built yet.
- **Size:** the bundle is 78 MiB, and 182 MiB with its closure (ruby,
  glibc, openssl). Three trims got it there:
  - The extensions' `mkmf.log` files named gcc and binutils, which kept the
    whole compiler in the closure.
  - tailwindcss-ruby's own Tailwind (104 MiB) never runs, since the CSS is
    built with nixpkgs'. Its removal is in `flake.nix`, not the function.
  - The precompiled gems carry an extension for each of rubies 3.2 to 4.0,
    and only this ruby's is kept.

What the spike's server needed:

- **A UTF-8 locale.** With none, ruby reads text as US-ASCII and
  commonmarker refuses it. The launcher sets `LANG=C.UTF-8` where nothing
  has.
- **Zoneinfo.** tzinfo only looks where distributions keep it, and the
  build's sandbox has none. `config/boot.rb` now points tzinfo at `TZDIR`
  when it's set. NixOS sets it, and the launcher sets it to nixpkgs' tzdata
  where nothing has.
- **An explicit bind.** Puma, run directly, listened on `[::]`, and the
  native environment's guard (`config/puma.rb`) stopped it, as designed.
  The launcher binds `127.0.0.1`.
- **Puma run directly, not `rails server`,** which makes directories under
  `tmp/` in `Rails.root`.

The results, from a clean environment (`env -i`, the system's `PATH`, a new
`XDG_DATA_HOME`):

- `db:prepare` makes the database, and the launcher makes the secret.
- The dashboard, the desktop tab strip and the CSS answer, and the server
  listens on 127.0.0.1 only.
- **First `/up`: 2.56s with the cache the build made, 4.1s without it,**
  and 5.8s on a new database. Bootsnap's cache comes from booting the app
  once during the build, after setting every mtime to 1, which is what the
  store sets. It's read at run time with `BOOTSNAP_READONLY`.
- The checkout's warm boot is 1.6s. Most of the difference is `db:prepare`
  booting the app once more before Puma does.
- `checks.overbee` does the same in the sandbox: a new database, `/up`, and
  the dashboard, on a machine with no tmux.

**For step 4,** what the spike left as environment variables or
fallbacks:

- The database is `DATABASE_URL`, and the secret is `SECRET_KEY_BASE`. Both
  belong in the app's own config.
- Logs fall back to stderr at WARN, with a warning that `log/` can't be
  written. They should go to stdout at the native level.
- `db:prepare` should run in the server's process, which saves a boot,
  about 1s, on every launch.

**The closure is 625 MiB,** and the server itself is 28 MiB. The editor it
serves (openvscode-server, node, python, icu) is about 320 MiB of that.

## 4. The `overbee` package

The app's source is filtered with `lib.fileset`, without `spec/`, `tmp/`,
`log/`, `storage/` or `desktop/`. It's paired with the bundle from 3, and
its CSS is built once with nixpkgs' `tailwindcss_4`. `Rails.root` is a store
path, so nothing writes under it.

| What | In the checkout | In the package |
|---|---|---|
| Database | `storage/native.sqlite3` | `$XDG_DATA_HOME/overbee/native.sqlite3`, by an env var in `database.yml` |
| Secret | `tmp/native_secret.txt` | `$XDG_DATA_HOME/overbee/` |
| Puma's pidfile | `tmp/pids/` | none (`PIDFILE` is still read) |
| Bootsnap's cache | `tmp/cache` | built during the build and read-only (see 1) |
| Tailwind's output | built by `bin/native` at each start | built once, in the package |
| The editor's sockets, without `XDG_RUNTIME_DIR` | `tmp/editors` | `$XDG_CACHE_HOME/overbee/editors`, for both |
| Logs | `log/` | stdout, which the desktop app writes to its log |

`bin/overbee-server` sets `RAILS_ENV=native`, the bundle's environment and
these paths. It runs `db:prepare`, which on first start is the whole setup,
then runs Puma on 127.0.0.1 and the port it's given. `OVERBEE_EDITOR` is the
editor package, as in the dev shell.

### As built

- **One variable for the state:** `OVERBEE_DATA_DIR`. The native
  environment keeps its secret there (`secret_key_base`), and
  `database.yml` its database (`native.sqlite3`). Without it, a checkout
  keeps both where it always has. `overbee-server` sets it to
  `$XDG_DATA_HOME/overbee`.
- **`bin/server`** is the server in one process: it boots the app, runs
  `db:prepare`, then starts Puma on the app it booted. The checkout's
  `bin/native` runs it too, after building the CSS.
- **The bind:** `config/puma.rb` called `port` before the native block set
  the default host, so Puma bound `[::]` whenever no `-b` was given. The
  default host now comes first, and nothing passes `-b`.
- **Logs** go to stdout in native, as production's do.
- **The editor's sockets,** without `XDG_RUNTIME_DIR`, go in
  `$XDG_CACHE_HOME/overbee/editors` rather than `tmp/editors`.
- **The launcher** is left with only what packaging decides: the bundle,
  bootsnap's read-only cache, the editor, a UTF-8 locale and zoneinfo.

First `/up` from a clean environment is now **1.52s, from 2.56s,** and
1.82s on a new database, from 5.8s. That's faster than the checkout's
warm boot (1.6s), which ran `rails server`.

## 5. Tools

`Host.child_env` takes every `/nix/store` entry off `PATH` for what overbee
starts, so a tool the package carries can't simply be on `PATH`. It's passed
by absolute path instead, as `OVERBEE_EDITOR` is.

- **tmux:** the machine's if it has one, else the package's (an absolute
  path, `OVERBEE_TMUX` or similar). This applies to this machine only, since
  remote hosts use their own. A tmux client has to match the server it
  attaches to. Preferring the machine's tmux keeps the sessions you start
  yourself visible, as they are today.
- **The MCP bridge** (`ruby bin/rbbot-mcp-bridge`, for Claude replies) is
  overbee's own code running on this machine. It runs with the package's
  ruby, by absolute path.
- **git and diff,** which overbee's server runs itself (`Rbbot::Diff`): the
  wrapper adds the package's after the machine's on the server's own `PATH`.
- **systemd-run** comes with the system. Where it's missing, tmux servers
  start without a scope rather than failing.
- **ssh and nix** are the machine's, as is **claude**, which is optional.

### As built

- **`OVERBEE_TOOLS`** is the bin of a `buildEnv` of tmux, git and
  diffutils. `Host.child_path` adds it at the end, after the machine's own,
  and the launcher puts it at the end of the server's own `PATH`, with
  coreutils. So the machine's tmux wins where there is one.
- **The MCP bridge** runs on `RbConfig.ruby`, the server's own ruby.
- **systemd-run:** `Host#scoped` leaves it out when it isn't on the child
  `PATH`.
- `checks.overbee` runs `tmux -V` and tproj through `Host` in a sandbox
  that has neither.

## 6. Scripts run with the project's Ruby

Today, `Rbbot::Runner` and `Rbbot::Probe` run `ruby -C <dir>` with the
host's plain `PATH`, and never load a project's flake. So something like
`system("rails", "db:migrate")` only works if the host's own ruby and gems
happen to suit the project. The goal is for that to work in any project with
a flake, on this machine or a remote one:

- **Which flake:** a `flake.nix` in the project's directory first, else
  one at its git root (`git rev-parse --show-toplevel`, on the host).
- **A project with a flake:** the script runs in its dev shell, as
  `nix develop <dir> --command ruby -C <dir> -e WRAPPER`, over SSH for a
  remote project, with that machine's nix. `--command` runs the shell hook,
  so exports like `GEM_HOME` apply, and whatever the script starts inherits
  the project's environment.
- **A flake whose dev shell has no ruby:** overbee's fallback environment,
  `packages.rbbot-ruby` (below), still inside the project's dev shell. The
  project's other tools stay on `PATH`, with the fallback's ruby after them
  and before the machine's own `PATH`.
- **No flake:** the host's ruby. On this machine that's `ruby` on the
  machine's `PATH`. On a remote one it's `env ruby` in its SSH login.
- **No flake, and no ruby on the host:** `rbbot-ruby`. On a bare machine,
  the desktop app's target, scripts then work right away.

**`packages.rbbot-ruby`** is a ruby environment overbee's flake maintains.

- It holds a pinned ruby (overbee's `ruby_4_0`) and the gems rbbot's
  extensions need, already installed. They come from a small lock, with
  the same method as 3.
- It's one store path. On this machine it's part of the package. A remote
  host gets it by `nix copy`, as the editor does (`Editor`), which sends
  only what the host lacks.
- **Telling a dev shell has no ruby:** `nix print-dev-env --json` gives the
  dev shell's own `PATH`, without the outer one. If no `ruby` is on it, the
  shell has none. The result goes in the per-project environment cache.
- Since it comes with the extensions' gems, nothing is installed into it.
  Installing missing gems only remains a question for a project's own ruby.
- It runs tproj (see 2) on every host.
- **Cost:** each run evaluates the dev shell. If `bench:rbbot` shows that's
  too slow, the environment from `nix print-dev-env` is cached per project,
  keyed on `flake.nix` and `flake.lock`, and sourced before running ruby.
- **To check:**
  - A flake file git doesn't track yet, which nix won't see.
- **Extension gems, for a project with its own ruby,** go into the
  project's gems. `Rbbot::Extensions` installs what's missing with
  `gem install`, in the dev shell's environment:
  - It installs into the `GEM_HOME` the dev shell sets, as overbee's own
    does (`~/.local/share/gems/...`).
  - Without one, the store's gem directory isn't writable, so RubyGems
    installs to the user's gem directory, which plain ruby also finds.
  - The project's `Gemfile` and lock aren't touched. Scripts run plain ruby,
    not `bundle exec`, so the gems are found anyway.
  - To check: a dev shell that sets `BUNDLE_PATH` without `GEM_HOME`.

### As built

- **`packages.rbbot-ruby`** (`nix/rbbot-ruby.nix`) is overbee's ruby, with
  faraday and activesupport from `nix/rbbot-ruby/Gemfile.lock`, built the
  same way as 3, and tproj. Its gems are added by a file `RUBYOPT`
  requires, and only in that ruby, so a different ruby a script starts
  isn't handed gems built for this one. The closure is 118 MiB, mostly
  ruby and glibc, which an SSH host fetches from its binary cache.
- **`RbbotRuby.on(host)`** is its path on the host. On this machine that's
  the package. An SSH host gets it with `nix copy` (`Host#copy_store_path`,
  which the editor now uses too) and a GC root in
  `~/.cache/overbee/rbbot-ruby`. One copy runs at a time per host, a
  failure waits a minute before trying again, and tproj's listing doesn't
  wait for it.
- **Choosing the ruby** is `Rbbot::Runner::LAUNCH`, run with `sh -c` on the
  host. Telling whether a dev shell has a ruby didn't need `nix
  print-dev-env`. The dev shell's `PATH` comes before the host's, so a
  `ruby` in it that isn't the host's is the dev shell's own.
  - `nix develop` gets `--no-write-lock-file`, so a project without a lock
    is left alone, and `warn-dirty` off, since its warnings would be the
    script's stderr.
  - The wrapper starts the script with `RbConfig.ruby`, the ruby it runs
    on, rather than `ruby` from `PATH`.
- **Cost:** a script in overbee's checkout, through its flake, takes 269ms
  against 95ms with the host's ruby (`bench:rbbot`). That's with a dirty
  tree, which nix copies to the store each time, so the cache the plan
  allowed for isn't needed yet. A large repo may want it.
- **Extension gems:** in a dev shell (`IN_NIX_SHELL`), the gems go into the
  project's `GEM_HOME`, or the user's gem directory when `GEM_HOME` is the
  store's. Without a flake they still go in `~/.cache/overbee/rbbot/gems`.
- **A flake git doesn't track yet** counts as no flake, since nix won't
  read it.
- **Over SSH**, checked on 2027-01-01: nax has run scripts in projects on
  frix, phx and xtv, overbee's own flake among them, and khoa has the
  rbbot-ruby that `nix copy` sent it, with its GC root.

## 7. The desktop app

- The wrapper sets `OVERBEE_SERVER` to the `overbee` package's
  `bin/overbee-server`, and `start_native` runs that directly. There's no
  direnv or `nix develop` in the way, so `PR_SET_PDEATHSIG` can back up the
  pipe watchdog.
- A checkout is used only when `OVERBEE_ROOT` says so, for development. The
  guessing (the current directory, `~/projects/overbee`) goes away.
- The server's log is `$XDG_STATE_HOME/overbee-desktop/server.log`, and the
  failure message points there.
- **Single instance:** `NON_UNIQUE` goes, and launching the app again opens
  a new window in the running one. That fixes quitting one copy killing the
  server under another. The server belongs to that one process.
- A server already answering on 3337 is used as it is, as today. That's how
  the checkout's `bin/native` can still stand in.

### As built

- **The packaged server** is the wrapper's `OVERBEE_PACKAGED_SERVER`, the
  `server` setting's default, so `--server`, `OVERBEE_SERVER` or
  `desktop.yml` can point it elsewhere (`desktop/settings.js`). `root`
  (`--root`, `OVERBEE_ROOT`) wins when it's set, and runs the checkout's
  `bin/native` in its dev shell as before.
- **Settings:** every one is a flag, an environment variable, and a key in
  `$XDG_CONFIG_HOME/overbee/desktop.yml` (`~/.config` by default), in that
  order, read with the `yaml` npm package, which the package gets from
  `desktop/package-lock.json` (`importNpmLock`). A bad value or an unknown
  key gets a warning on stderr and is skipped. `checks.desktop` runs
  `desktop/test/` with node's test runner.
- **Single instance:** the server starts in `do_startup`, which only the
  primary instance runs, and `do_activate` presents the window there is.
  It's one window, since the tabs' state (`tabs.json`) is one.
- **Stopping:** the server gets `PR_SET_PDEATHSIG` as well as the pipe
  watchdog. Tested: quitting, SIGTERM, and SIGKILL of the app each stop
  it, and a second launch hands off to the first without a second server.
- **With nothing to start,** the window says so rather than the app
  exiting with a message on stderr.
- `packages.overbee-desktop` and `packages.default` are the desktop app;
  `packages.desktop` stays as their old name.
- **Since it's Electron** (`desktop/main.js`), there's no
  `PR_SET_PDEATHSIG`, which Node can't set; the pipe watchdog alone stops
  the server when the app is killed, and does within a second. The server
  starts through bash, which closes the descriptors it would inherit from
  Chromium, as Python's `close_fds` did.
- **SearXNG, for `web_search`:** the wrapper sets `OVERBEE_PACKAGED_SEARXNG`
  to `nix/searxng.nix`'s `overbee-searxng`, the `searxng` setting's default.
  In native mode (no `url`), the app checks `127.0.0.1:8888/healthz`
  (`searxng-port`, which the server and SearXNG are told), and when
  nothing answers, starts it beside the server, the same way (its own
  process group, the pipe watchdog, `searxng.log` beside `server.log`), and
  stops it when it quits. One that was already answering is used and left
  running. The launcher binds 127.0.0.1, turns JSON results on and the
  limiter off, and keeps a secret it makes the first time in overbee's data
  directory (`searxng_secret`). The native environment looks for SearXNG
  there without any setting up (`config.x.searxng_url`), so `web_search`
  works out of the box. A URL saved in Settings takes its place.
  `checks.searxng` starts the package from nothing and asks it for JSON.
  It adds about 133 MB, mostly Python, to the app's closure. Tested: it
  starts beside the server and stops with it, and an existing SearXNG on
  the port is used and outlives the app.

## 8. Checks

- `checks.overbee`: boots the packaged server against a database in the
  build's temporary directory, and checks that `/up` answers 200.
- By hand: a machine with no clone installs overbee-desktop and opens it.
The server starts and the dashboard shows. Quitting stops the server, and
tmux sessions it started live on. Still to do. xtv would serve: it has
overbee-desktop and no clone, and hasn't run a server of its own yet (as of
2027-01-01, it has no `~/.local/share/overbee`).

## Packaging as a normal nix application

- **Outputs:**
  - `packages.overbee`: the server.
  - `packages.overbee-desktop`: the desktop app, which depends on
    `packages.overbee`.
  - `packages.default`: the desktop app.
  - The apps that go with them, and `overlays.default`.
- **`meta`:** description, `mainProgram` and platforms. A license gets
  chosen if it's ever released.
- **As built:** `packages.overbee` (with `bin/overbee-server` and
  `bin/overbee-rails`, a console or runner on the packaged database),
  `packages.overbee-desktop` (also `desktop` and `default`),
  `packages.rbbot-ruby`, and `overlays.default` with all three and
  `rbbot`. `nix flake check` passes on x86_64-linux. aarch64-linux
  evaluates, but nothing's been built for it.
- **Nothing at build time or run time reads the checkout.** State lives in
  XDG directories, and tools are store paths or the machine's.
- **Later, perhaps:** a NixOS or home-manager module that runs
  `packages.overbee` as a service. That could replace
  `config/deploy/overbee.service` for production.
- **What a release would still need,** beyond this work: the production
  config names my domains (`config/overbee.yml`, underbee), and the app id
  is `io.mrks.Overbee`. The native environment doesn't use any of the
  production config. It would also need a decision on who owns tproj.
