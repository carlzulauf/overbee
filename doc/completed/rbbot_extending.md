# Extending rbbot

Status: complete. Both ways are built and in use. This is a guide, kept up to
date as they change, rather than a plan.

rbbot can be extended in two ways, both by adding a Ruby file to overbee's
repository, which is found without registering it anywhere:

- **A tool**, in `lib/rbbot/tools/`, is something new the model can call,
  beside `execute_ruby`. It's a class that runs inside overbee, on nax, and
  does what it does on the chat's host through the context.
- **An extension**, in `lib/rbbot/ext/`, is Ruby loaded before every script
  the model runs with `execute_ruby`, on the chat's host: a gem, helper
  methods or classes that scripts then use without requiring anything. Its
  docs are added to `execute_ruby`'s description, so the model knows it's
  there.

Most things are better as an extension. The model's work stays in scripts,
which are linted, approved and recorded, and an extension just makes those
scripts shorter. A tool is for what a script can't do well: something that
needs overbee itself (its database, its models, a secret), its own approval,
or a shape a weaker model gets wrong as a script, as with `edit_file`.

Agents working on overbee have the `extend-rbbot` skill
(`.agents/skills/extend-rbbot/`, linked into `.claude/skills/`), which points
here.

## Adding an extension

An extension is a file in `lib/rbbot/ext/`, named for what it adds, in
snake case. The files are loaded in the order of their names. It's plain Ruby
for the host's `ruby`, not overbee's: none of overbee's code, gems or
constants are there, only Ruby's standard library and the gems it names.

```ruby
# rbbot-gem: faraday ~> 2.15
# rbbot-doc: `Faraday` is there for HTTP requests, loaded on first use, so
#   don't require it or shell out to curl: `Faraday.get(url, params,
#   headers).body`, ...
autoload :Faraday, "faraday"
```

The comments at the top of the file, before its code, tell overbee about it:

- **`# rbbot-doc: text`** is a line added to `execute_ruby`'s description,
  under "These are loaded before every script, without a require". Comment
  lines indented under it (`#   more`) carry on the same line. A file can
  have several. Say what's there and how to use it, with an example or two,
  and what not to do instead. It goes to the model with every request, so
  keep it short.
- **`# rbbot-gem: name requirements`** is a gem the extension needs, with
  optional version requirements split by commas (`json >= 2, < 4`). It's
  activated before the extension's code runs, so a plain `require` finds the
  right version.

Then the code. Top-level methods (`def greet(name) = ...`) and constants
are seen by the script, as if it had defined them. Keep in mind that every
script pays for loading every extension:

- Load a library on first use with `autoload` when that's enough, as the
  Faraday extension does. Core extensions, like ActiveSupport's, have to be
  loaded up front. ActiveSupport costs about 0.2s a script.
- Don't print anything, change the directory or read stdin. Warnings go to
  the script's stderr, which the model reads.
- Don't use `__END__`. The script's own `DATA` is its own.

### Gems

A gem an extension names is installed on each host the first time a chat
there needs it: the environment probe, which runs when a chat starts, lists
the gems the host hasn't got, and overbee then installs them on the host
(recorded as an `install_gems` script). Where they go depends on the ruby
the script runs on (see `Rbbot::Runner`):

- **A project's flake, with its own ruby:** into the project's gems, the
  `GEM_HOME` its dev shell sets, or the user's gem directory when there's
  none. The project's `Gemfile` isn't touched.
- **rbbot-ruby,** when the flake's dev shell or the host has no ruby: it
  comes with them (`nix/rbbot-ruby/`), so nothing's installed.
- **The host's own ruby:** into `~/.cache/overbee/rbbot/gems/<ruby>-<version>/`
  there, apart from the host's own gems, and only rbbot's scripts see that
  directory. Programs a script starts see the host's gems as they were.
  Deleting the directory on a host just means they're installed again.

The gems it needs should be pure Ruby, or need nothing beyond what the
host's Ruby already has. A host may have no compiler, and the dependencies
the host's Ruby has as default or bundled gems (json, bigdecimal, logger and
so on) are used as they are, not installed again.

Keep the requirements in step with overbee's own `Gemfile.lock`, which is
what the specs run with, and with rbbot-ruby's (`nix/rbbot-ruby/Gemfile`):
`spec/lib/rbbot/extensions_spec.rb` checks each requirement against both. Add
the gem to both Gemfiles if it isn't there, and run `bundle lock` in
`nix/rbbot-ruby`.

If a gem couldn't be installed, the chat's system prompt says so, and
the extension is skipped with a warning on each script's stderr, so scripts
still run, without it. An extension that doesn't parse is left out
altogether, with a warning in overbee's log.

Because a script has rbbot's ActiveSupport activated, requiring a project's
own bundle into a script (`require "bundler/setup"`) can clash with it. Run a
project's code through its commands instead, as the extension's doc tells
the model.

### Trying it

Extensions are read from disk for each script, so a new or changed one is
used by the next script, without a restart. To try one outside a chat:

```sh
bin/rails runner '
  context = Rbbot::Context.new(host: Host.first, directory: Dir.pwd)
  context.environment # probes, and installs missing gems
  puts Rbbot::Tools.call("execute_ruby", {code: %(puts "hello_world".titleize)}, context)
'
```

`Rbbot::Extensions.prelude` is the file that goes to the host, and
`Rbbot::Tools::ExecuteRuby.new.description` is what the model reads.

The specs load `spec/fixtures/rbbot/ext/` in place of `lib/rbbot/ext/`, so
they don't install gems on the machine running them. A new extension needs
no spec of its own beyond what `extensions_spec.rb` already checks of every
one (that it parses and its gems fit the bundle), but one with real logic
should have one.

### How it works

`Rbbot::Extensions` (`lib/rbbot/extensions.rb`) lists the files and builds
the prelude: rbbot's gem directory put ahead of the host's gem paths, then
each extension, its gems activated and its code wrapped in a `rescue
LoadError`. `Rbbot::Context#run_ruby` passes it to `Rbbot::Runner` for
scripts that are linted, the model's own, and not for overbee's (the probe,
`read_file` and so on). The runner's wrapper writes it to a file in its
temporary directory and runs `ruby -r <prelude> -`, so the script's line
numbers stay its own. The prelude isn't part of the script's record, which is
the script as the model wrote it and as it ran. `lib/rbbot/ext/` is in
`config.autoload_lib`'s ignore list, since its files aren't overbee's
constants.

## Adding a tool

A tool is a class in `lib/rbbot/tools/`, one per file, named after the file:
`lib/rbbot/tools/read_file.rb` defines `Rbbot::Tools::ReadFile`, which the
model calls as `read_file`. `Rbbot::Tools` lists the directory, so a new file
is a new tool, and Zeitwerk reloads a changed one in development.

```ruby
module Rbbot
  module Tools
    # What it's for, for whoever reads this next
    class CountLines < Tool
      description <<~TEXT.squish
        Counts the lines of a file in the project. Use it rather than a script
        when ...
      TEXT
      parameters properties: {path: {type: "string", description: "The file, relative to the project"}},
        required: %w[path]

      SCRIPT = <<~RUBY
        require "json"

        path = JSON.parse(DATA.read).fetch("path")
        puts File.foreach(path).count
      RUBY

      def call(arguments, context)
        script = context.run_ruby(Rbbot.with_data(SCRIPT, path: arguments["path"]), tool: name, lint: false, approve: false)
        return "Error: #{script.stderr.strip}" unless script.success?
        "#{arguments["path"]} has #{script.stdout.strip} lines."
      end
    end
  end
end
```

- **`description`** is what the model reads to decide when to call it.
  Say what it does, and when to use it rather than a script.
- **`parameters`** is a JSON Schema object's properties and `required`.
  Required arguments are checked before `call`, and a missing one is an error
  the model reads.
- **`call(arguments, context)`** gets the arguments with string keys, and
  returns the text the model reads, or an `Rbbot::Image` for the model to
  look at, when `context.images?` says it can be shown one (a Claude
  chat's model, through MCP), as `read_file` does. Don't raise for something the model did
  wrong: return an `Error: ...` it can act on.
- **Work on the host goes through `context.run_ruby`**, so it's recorded as a
  `Script` like everything else: Ruby that overbee writes, with the call's
  data after `__END__` (`Rbbot.with_data`), so the script stays the same,
  and readable, whatever the data. `lint: false` and `approve: false` are
  for overbee's own fixed scripts. Ruby built from the model's input should be
  linted and approved, as `execute_ruby`'s is. An edit, or anything else that
  should be shown before it happens, can ask with
  `context.request_approval(kind, payload)`, as `edit_file` does. Output
  that's data, which would only bloat the record and its search index,
  can be left out of it with `record_stdout:`, a lambda from the output to
  what's kept; the returned script still has it all in `full_stdout`.
- **A file's bytes**, bigger than the 4 MB `run_ruby` keeps of a stream,
  move with `context.copy_from_host(path, to: io, limit:, tool:, summary:)`
  and `context.copy_to_host(path, from: io, size:, tool:, summary:)`, as
  `upload_attachment` and `read_attachment`'s `save_to` do. Each asks for
  approval (a `:transfer`, with summary, a sentence saying what's copied
  where), streams through `Rbbot::Transfer`, and records a `Script` without
  the bytes. `Context.failure(script)` is what to tell the model when it
  didn't work.
- **Plain Ruby shared with a host script**, as `Rbbot::ImageHeader` and
  `Rbbot::NumberedLines` are, can be a file in `lib/rbbot/` with nothing
  of overbee's in it, whose source the tool's script carries (see
  `ReadFile::SCRIPT`), and which the tool can also use in overbee.
- **`available?(context)`** leaves the tool out of a chat, as
  `activate_skill` is when there are no skills. `description(context)` and
  `parameters(context)` can be overridden when they depend on the chat.
- **Naming another tool** in a description, a parameter's or an error,
  use `tool(:read_file, context)`, never the bare name: a Claude chat's
  model knows the tools as Claude Code names them (`mcp__rbbot__read_file`).
  A description that names one is a `description(context)` method, so it
  has the context. rbbot's instructions, `lib/rbbot/instructions.md.erb`,
  are ERB (`Rbbot::Prompt`) for the same reason: `<%= tool(:read_file) %>`
  names a tool, and `<%- if context.claude? -%>` or `context.images?`
  keeps a part to the models it's for.
- Code in a tool runs inside overbee, as trusted code from the repo, so it
  can use overbee's models and gems. It shouldn't reach a host any way but
  through the context.

`Rbbot::Tool` (`lib/rbbot/tool.rb`) is the base class, and
`Rbbot::RubyLlmTool` wraps each tool for RubyLLM, with its approvals, so a
tool doesn't depend on the client.

### Its spec, and the docs

Tools are specced in `spec/lib/rbbot/tools_spec.rb`, through
`Rbbot::Tools.call`, the way the model calls them, with real scripts on the
local host. Its registry spec lists every tool's name, so a new one goes
there too. Then add it to the Tools table in `doc/completed/rbbot.md`.
