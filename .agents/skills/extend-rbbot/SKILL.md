---
name: extend-rbbot
description: Add a tool or a Ruby extension to overbee's rbbot. Use when asked to give rbbot's models a new tool (lib/rbbot/tools/), or to make a gem, helper method or class available to every execute_ruby script (lib/rbbot/ext/), or when changing either.
---

# Extending rbbot

How to do this is written up for people and agents alike in
`doc/completed/rbbot_extending.md`, at the root of the overbee repository
(`../../../doc/completed/rbbot_extending.md` from this skill). Read it all before
starting: it says which of the two to choose, how each is written, and how to
test it.

In short:

- **Prefer an extension** (`lib/rbbot/ext/<name>.rb`) when the model could do
  the work in a script, given a gem or a helper. It's plain Ruby for the
  host's `ruby`, loaded before every `execute_ruby` script, with
  `# rbbot-gem: name requirements` and `# rbbot-doc: text` comments at the top.
  The doc lines go in `execute_ruby`'s description, with every request, so
  keep them short. Every script pays to load it, so `autoload` what you can.
- **Write a tool** (`lib/rbbot/tools/<name>.rb`, a `Rbbot::Tool` subclass)
  only for what a script can't do well. Everything it does on the host goes
  through `context.run_ruby`, and a mistake by the model is a returned
  `Error: ...`, not an exception.

When done:

- Run `bundle exec rspec spec/lib/rbbot` and `bundle exec standardrb` on the
  files changed. A new tool's name goes in the registry spec in
  `spec/lib/rbbot/tools_spec.rb`, and in the Tools table in `doc/completed/rbbot.md`.
  A new gem goes in overbee's Gemfile too, with requirements that fit
  `Gemfile.lock`.
- Try it as the doc's "Trying it" says, and show what the model now reads
  (`Rbbot::Tools::ExecuteRuby.new.description`, or the tool's own).
- If the way extensions or tools work has changed, update
  `doc/completed/rbbot_extending.md` to match.
