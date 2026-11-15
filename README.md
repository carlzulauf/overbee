# Overbee

Web terminals for tmux. Lists, attaches to and creates tmux sessions on nax and
other tailnet machines, launches `tproj` projects, and signs in through underbee.

Machines are kept in the database, and added, disabled and deleted on the
dashboard. `config/hosts.yml` seeds them when the database is created.

## Editor

A session's menu opens its directory in a browser VS Code, openvscode-server
from the flake's nixpkgs, which overbee starts and proxies under
`/editors/<host>`, behind its own sign in. There's one server per machine,
left running across overbee restarts. A window that loses its connection
keeps its session on the server for 24 hours, and the server stops itself 5
minutes after its last window's session has gone. An editor left open past
that asks to be reloaded, and its reconnecting starts the server again. On an SSH machine, overbee has it fetch
that same store path from cache.nixos.org with `nix-store --realise` (kept by
a GC root in `~/.cache/overbee`), starts it on a socket in
`$XDG_RUNTIME_DIR/overbee`, and reaches it through an `ssh -L` tunnel, so the
machine only needs nix. The editor takes overbee's light, dark or auto theme
as its default, and every folder is trusted, without asking. Its own
settings and extensions are kept in `~/.openvscode-server` on each machine. Webviews, like the Markdown preview,
need a secure context, which `http://nax:3336` isn't.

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

## Production

`bin/deploy` pushes to origin, then builds and restarts the `overbee` user service
on nax. `config/master.key` is copied to nax by hand, once. It serves
`https://overbee.mrks.io`, proxied by dokku on blyt, and `http://nax:3336` on the
tailnet. `journalctl --user -u overbee -f` on nax follows its log.
