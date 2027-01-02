# Overbee

Among the most niche development environments ever conceived.

* Do you like Ruby?
* Do you like tmux?
* Do you specifically use a tmux session per project to run your day-to-day development workflows?
* Do you like to manage multiple machines?
* Are all of those machines running nix/NixOS?
* Do you think web and electron GUIs are fine, actually?
* Does having per-project codium, tmux sessions, and amphibious chat in one sprawling GUI appeal to you?
* Do you want support for local models (OpenAI API compatible), openrouter, and using your claude subscription instead of API prices?
* Do you want to restrict your agent's tool calls to only well-formatted ruby, for some reason?

If you answered yes to every single one of these questions, I may have built something for you. Only incidentally, though, because I built it for me.

## Machines

Manage whatever machines you can ssh to, so long as they have nix.

Overbee will ship the packages for vscode server and the ruby runtime environment.

## Three Apps in One

1. Overbee - The rails web server at the heart of all this. It runs both my public work-from-any-machine across-all-my-machines instance, and runs in local mode to power the desktop electron app.
2. Overbee Desktop - The electron wrapper. Mostly manages tabs and starts/stops the local server. Can also be pointed at a remote server.
3. rbbot CLI - A CLI for overbee's friendly agent, rbbot.

### Rails Server

Installable as a standalone server. Easiest method is to have direnv with nix-direnv enabled, then:

* clone this repo
* cd into repo
* `direnv allow` - builds/activates nix flake
* `bin/setup`

You can now access overbee via `http://localhost:3335`

![The dashboard, with a column of projects for each machine](doc/screenshots/dashboard.png)

### Desktop

![Overbee Desktop, with a tab strip of projects and their tools](doc/screenshots/desktop.png)

Currently only tested on gnome in NixOS.

To try it without installing anything:

```
nix run github:carlzulauf/overbee#desktop
```

To install it on NixOS, add overbee to your flake's inputs and its overlay to nixpkgs:

```nix
{
  inputs.overbee.url = "github:carlzulauf/overbee";

  outputs = { nixpkgs, overbee, ... }: {
    nixosConfigurations.my-machine = nixpkgs.lib.nixosSystem {
      modules = [
        ({ pkgs, ... }: {
          nixpkgs.overlays = [ overbee.overlays.default ];
          environment.systemPackages = [ pkgs.overbee-desktop ];
        })
      ];
    };
  };
}
```

That puts `overbee-desktop` on your PATH, and Overbee in your app launcher. It runs its own local server on `127.0.0.1:3337`, with its data in `~/.local/share/overbee`. Set `OVERBEE_URL` or pass `--url` to point it at another overbee instead.

Each of its flags can be set in `~/.config/overbee/desktop.yml` too (or under `$XDG_CONFIG_HOME`), by the flag's name, so it opens your overbee with no arguments, from the app launcher too:

```yaml
url: https://overbee.example.com
```

A flag wins over its environment variable, and the variable wins over the file. `overbee-desktop --help` lists them all: `url`, `native-port`, `searxng-port`, `root`, `server` and `searxng`.

If you want to tinker with overbee desktop, clone the repo and run this from it:

```
nix run .#desktop
```

### rbbot CLI

A CLI wrapper for the overbee API it's connected to. Includes chat, with support to see and resume web chats.

![A web chat resumed in the terminal with rbbot --resume](doc/screenshots/rbbot-cli.png)

Even I haven't used this one much, so I don't suggest you do yet either. But, if you want to:

```
nix run github:carlzulauf/overbee#rbbot -- --host http://localhost:3337
```

Or add `pkgs.rbbot` to `environment.systemPackages`, with the overlay from the desktop instructions above.

It talks to my overbee unless told otherwise, so point it at yours with `--host` or `RBBOT_HOST`: `http://localhost:3337` for the desktop app's server, or `http://localhost:3335` for `bin/dev`. Neither needs a sign-in. See [doc/completed/rbbot-cli.md](doc/completed/rbbot-cli.md) for the rest.

To run rbbot from a local clone of this repo, install its gems once, then run it:

```
(cd rbbot-cli && bundle install)
bin/rbbot --host http://localhost:3335
```

## rbbot - Your Ruby-loving robot

Pronounced "ribbit", like the frog sound.

![An rbbot chat on a project's page, with a tool call folded away](doc/screenshots/rbbot.png)

A simple agent harness that only exposes a few tools to the agent. No shoveling python scripts into bash commands here. The primary tool available is execute_ruby, which forces agents to write well-formatted ruby your human eyes might be able to read.

Maybe we're past reading and writing code, but ruby is beautiful and the way I think, so rbbot thinks that way too.

## More Features

There is so much already and I'm adding more all the time, for now. I'll let some more screenshots do the talking:

A project's tmux session in the browser, with an on-screen key bar for phones:

![A web terminal attached to a project's tmux session](doc/screenshots/terminal.png)

A project's VS Code, served from whichever machine it's on:

![A project open in the browser editor](doc/screenshots/editor.png)

Models from Claude subscriptions, OpenRouter, or anything OpenAI-compatible:

![The Models page, with servers and the chat models](doc/screenshots/models.png)

## Production

A push to `main` on GitHub doesn't deploy production by itself. GitHub's webhook
for the repo posts each push to `https://overbee.mrks.io/webhooks/github`, signed
with the credentials' `github_webhook_secret`. When the push is to `main`, overbee
fetches it and shows that it's out of date: at the top of the settings page, with
how many commits behind `main` it is, and below Sign out in the account menu.
Either one's Deploy button starts `bin/deploy_latest` on nax, which pulls, then
builds and restarts the `overbee` user service (`bin/deploy_on_server`). So does
`bin/deploy`. It runs as a transient user unit,
`overbee-deploy-<time>-<sha>`, so it runs to the end whatever happens to the
overbee that started it; `journalctl --user -u 'overbee-deploy-*'` on nax has its
output.

`https://overbee.mrks.io` is dokku's nginx on blyt, proxying over the tailnet to
`nax:3336`. Its request bodies are limited to 5 GB, the most a file uploaded
to a project or attached in a chat can be; nginx answers a bigger one with a
413 before overbee sees it. `dokku nginx:set overbee client-max-body-size 5g`,
then `dokku proxy:build-config overbee`, on blyt, set it.

`bin/deploy` pushes to origin, then runs `bin/deploy_latest` on nax the same way,
as `overbee-deploy-<time>`, so it runs to the end even if the SSH session drops,
and follows its output. Only one deploy runs at a time: another waits for it,
then pulls, and stops there if that's deployed already. `bin/deploy` says how its
deploy went. `bin/deploy --force`
deploys again what's deployed already.

Before it migrates, each deploy copies the database to `storage/backups/` on nax
(`bin/backup_database`), and keeps the last 5. The deploy stops if the copy fails.
To go back to one, stop `overbee.service`, move `storage/production.sqlite3` and its
`-wal` and `-shm` files aside, copy the backup into its place, and start it again.
A migration that rebuilds a table others cascade from, as adding a foreign key
does in SQLite, needs `disable_ddl_transaction!`; without it, it's refused
(`config/initializers/sqlite_table_rebuilds.rb`), as it would delete their rows.

A chat's model deploys with `bin/deploy_from_chat` (see the `deploy-overbee`
skill) and then ends its turn. That script runs `bin/deploy` detached, logging to
`tmp/deploys/`. When the deploy is done, it runs `bin/rails chat:wake` on nax, which
sends the chat a message saying how it went and starts the model's next turn.

A reply that a restart cuts off anyway is carried on once overbee is up again,
with a note saying what happened. A chat is only carried on once in 20 minutes;
after that, the cut is logged as an error and the chat stays interrupted.

## License

[MIT](LICENSE). Vendored third-party code keeps its own license beside it, in
`emulators/*/vendor/`.
