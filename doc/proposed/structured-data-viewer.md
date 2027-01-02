# Structured data viewer

JSON, YAML and the like are shown as highlighted source, on an
attachment's page (`AttachmentViewComponent`) and in the Show file widget.
That's fine for a config file, and hard going for a 500 KB API response.
This would show them as a tree too: click to expand, collapse and find
your way around.

## What it does

- **A Tree / Source switch** on the file, remembered in the browser. Source
  stays the default until the tree has proved itself. View Raw and Download
  don't change.
- **Each object and array collapses**, with a summary when it's closed:
  `{5 keys}`, `[120 items]`. The first two levels start open.
- **Expand all and Collapse all**, and Alt-click to do the same below one
  node.
- **Copy a node's path** (`services.web.ports[0]`) or its value.
- **Filter** by key or value, opening what leads to each match.

## Formats

| Format | Parser | Notes |
| --- | --- | --- |
| JSON, JSON Lines | `JSON` | A JSON Lines file is an array of its lines |
| YAML | `Psych.parse_stream` | Its syntax tree, never `YAML.load`, so no objects are made, and anchors aren't expanded (a small file can expand to gigabytes) |
| JSONC, TOML | a gem each | Only if they're wanted enough to add one |
| CSV, TSV | `CSV` | A table with sortable columns, rather than a tree |
| XML, plist | `Nokogiri` | Elements as nodes, attributes as leaves; no network or external entities |

## How

1. `StructuredData.parse(text, name)` gives one kind of tree for every
   format: `Node(key, type, value, children)`, or nil if it can't be parsed,
   when the source is shown with the parser's error above it.
2. `DataTreeComponent` renders it as nested `<details>`, which collapse, take
   the keyboard and are found by the browser's search without JavaScript.
3. A small Stimulus controller adds expand all, copying and the filter.
4. `AttachmentViewComponent` and `Widgets::ShowFileComponent` both use it, so
   public pages get it too.

## Limits

Big files are where it matters most, and where it could hurt: 1 MB of JSON
can be 100,000 nodes. Render the open levels only, with each closed node's
children in a lazy Turbo frame, 200 at a time, and cap the depth.

## Order

1. JSON and YAML trees on attachment pages, with the switch
2. The Show file widget
3. Copy and filter
4. CSV tables, then TOML and XML if they're missed

## To decide

- Does a comment in YAML show in the tree? Psych drops them, so the source
  is the only place they'd be.
- Should the tree become the default for files over some size?
