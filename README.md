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

TODO: Insert screenshot

### Desktop

TODO: Insert screenshot

Currently only tested on gnome in NixOS.

TODO: Add NixOS system install instructions

If you want to tinker with overbee desktop, clone the repo and run this from it:

```
nix run .#desktop
```

### rbbot CLI

A CLI wrapper for the overbee API it's connected to. Includes chat, with support to see and resume web chats.

TODO: Insert screenshot

Even I haven't used this one much, so I don't suggest you do yet either. But, if you want to:

TODO: Add NixOS system install instructions

To run rbbot from a local clone of this repo:

```
bin/rbbot
```

## rbbot - Your Ruby-loving robot

Pronounced "ribbit", like the frog sound.

TODO: Insert screenshots

A simple agent harness that only exposes a few tools to the agent. No shoveling python scripts into bash commands here. The primary tool available is execute_ruby, which forces agents to write well-formatted ruby your human eyes might be able to read.

Maybe we're past reading and writing code, but ruby is beautiful and the way I think, so rbbot thinks that way too.

## More Features

There is so much already and I'm adding more all the time, for now. I'll let some more screenshots do the talking:

TODO: Insert more screenshots

## Production

`bin/deploy` pushes to origin, then builds and restarts the `overbee` user service
on nax.
