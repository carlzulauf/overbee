# tproj

A copy of tproj, the tmux project launcher, from dotbox
(`home/.local/bin/tproj`, at 86bddfc, 2026-11-09). Overbee lists a host's
projects with `tproj --list --json` and launches them with `tproj <name>`.
This copy comes with rbbot-ruby (`flake.nix`), which overbee copies to every
host, so a host needs no tproj of its own. It reads the host's
`~/.config/tproj.yml` and `~/.config/tproj.<hostname>.yml`.

It's copied again by hand when dotbox's changes. Like dotbox and overbee,
it's MIT licensed (overbee's `LICENSE`).
