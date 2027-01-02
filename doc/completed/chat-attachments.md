# Chat attachments

The goal: rbbot's models can work with a project's attachments, the files
overbee keeps for it. A model can **query** them (list and search), **read**
one (its text, an image to look at, or a copy onto the host), **display** one
in its reply, inline, as it does any other image or video, and **upload** a
file from the host as a new attachment, such as a screenshot it took or a
chart it drew. The CLI shows a displayed attachment as it was written, with a
link to it.

Attachments are what the project page already calls uploads: `Project`
`has_many_attached :uploads`, kept by Active Storage's Disk service
(`config/storage.yml`, in `OVERBEE_DATA_DIR` for the desktop app), and served
by `UploadsController` behind sign-in, with a sandboxing CSP and only safe
types inline. Nothing new is stored. What changes is that models can reach
them, and that replies can show them.

This builds on embedded media (`Markdown::Media`, `Markdown::Trust`,
`TrustedMediaHost`): replies already show images, video and audio, but only
from absolute http(s) URLs, loaded by themselves from trusted hosts and on a
click from the rest.

Status: complete. All eight steps are built, and in daily use on nax (see
As built, at the end).

## Progress

- [x] 0. This plan
- [x] 1. `attachment:` references in replies
- [x] 2. `list_attachments`
- [x] 3. `read_attachment`
- [x] 4. `upload_attachment`
- [x] 5. Where an attachment came from, on the project page
- [x] 6. The CLI
- [x] 7. Attaching files to my messages (optional)
- [x] 8. Docs, instructions and the system prompt

## Decisions

- **Attachments are the project's uploads.** There is one list per project,
  the one on its landing page. Files I drop there, files the model uploads
  and, later, files I attach to a message all go in it. In code they stay
  `uploads`; to the model, and in the chat, they're attachments.
- **A reply refers to an attachment as `attachment:ID`.** For example
  `![the chart](attachment:42)` or `[the log](attachment:43)`. The id is the
  `ActiveStorage::Attachment`'s, as on the project page. Rendering resolves
  it against the **chat's own project**, so a model can't show another
  project's files by guessing ids. An id that isn't the project's renders as
  "attachment 42 (not found)". It is not a path such as
  `/hosts/…/uploads/42`. `Markdown::Media` only fetches absolute http(s)
  URLs, so that a model can't make the page send GET requests to overbee's
  own routes, and a narrow scheme keeps that rule simple. The reference also
  survives the host or project being renamed, and reads well in the CLI.
- **Attachments are always trusted.** They're served by overbee itself, at
  its own origin, so loading one tells nobody else anything. They need no
  click, whatever the trusted media list says.
- **Same rules for showing as for serving.** An attachment is shown inline
  only when `UploadsController::INLINE` would serve it inline: images
  (SVG too, which an `<img>` never runs script in), video, audio, PDF and
  plain text, and HTML is a link that opens it in a tab. Anything else is a
  download link with its name and size, never an `<img>` or an `<iframe>`.
  (SVG and HTML were downloads at first: SVG became an image once uploads
  were served with `sandbox allow-scripts` and no `allow-same-origin`, and
  HTML a page that opens in a tab and is framed on the attachment's own
  page. HTML has since lost the sandbox, so games and the like work, and
  text of any type opens its page, highlighted: see `AttachmentView`.)
- **Display is Markdown, not a tool.** The model already writes Markdown to
  show things. The tools that return an attachment (`list_attachments`,
  `upload_attachment`) also give the line to display it, so the model can
  just copy it.
- **Reading an image gives it to the model, where it can look.** As
  `read_file` does: an `Rbbot::Image` when `Context#images?`, and a line
  about the image otherwise.
- **Uploading and saving onto the host need my approval.** Uploading copies
  a file off the host into overbee, and saving writes a file onto the host,
  so both go through `Context#request_approval` like a script (auto-run
  approves them). Listing and reading don't need approval, as `read_file`
  doesn't.
- **Uploads are marked as the model's.** The blob's metadata gets
  `{"source" => "rbbot", "chat_id" => …, "tool_call_id" => …}`, so the project
  page can say which chat a file came from and link to it.

## Design

### `attachment:` references

`Markdown.to_html` gets the chat's project, along with `id:` and `trust:`:
`Markdown.to_html(content, id:, attachments: Attachments.new(project))`.
`MessageComponent` passes `message.chat.project`. Compaction summaries and
tool call questions pass it too, or `nil`, which leaves `attachment:`
references as text.

- **Parsing.** Commonmarker keeps a link or image destination such as
  `attachment:42` as it is, and the sanitizer would drop it as an unknown
  scheme. So `attachment:` hrefs and srcs are rewritten before sanitizing,
  in `Media.unwrap`, into a marker attribute (`data-attachment="42"`, with
  an empty src), and resolved after.
- **Resolving.** `Attachments#find(id)` looks up
  `project.uploads.includes(:blob).find_by(id:)`, memoized per render. A
  reply that references the same file five times costs one query.
- **Showing.** It's built from the blob's `content_type`:
  - an image (`image/png|jpeg|gif|webp|avif`): `<img>` with
    `src = host_project_upload_path(…)`, linked to the same path, `alt`
    from the Markdown, or the filename
  - video or audio: `<video controls>` or `<audio controls>`
  - PDF or text: a link that opens it in a new tab, marked with its type
  - anything else: a link to `download`, with the filename and size

  Each keeps its media id (`message_N_media_I`), so a streaming message
  morphs around it as it does around other media.
- **Trust.** The resolved paths are relative, at overbee's own origin.
  `Media.show` treats an element with `data-attachment` as trusted, before
  `Markdown::Trust` sees it. `Markdown::Trust` itself stays as it is, for
  http(s) URLs only.
- **Links.** `[the log](attachment:43)` becomes a link to `show`, which
  serves it inline or as a download by its type, as now.

### Tools

Each tool is a class in `lib/rbbot/tools/`, available only when
`context.chat` has a project. The CLI's chats have one too, but a context
without a chat doesn't. Each returns plain text, or an `Rbbot::Image`.

**`list_attachments`** (`query`, `type`, `offset`, `limit`): the newest
first, 20 at a time. `query` matches the filename (`LIKE`, case-insensitive),
and `type` matches the content type's prefix (`image`, `video`, `text/csv`).
One line each, then the next offset when there are more:

```
42  chart.png        image/png   48.2 KB   2026-11-28 14:03  from this chat   ![chart.png](attachment:42)
41  access.log       text/plain  1.1 MB    2026-11-27 09:12  uploaded by me   [access.log](attachment:41)
More: offset 20
```

**`read_attachment`** (`id`, `offset`, `limit`, `save_to`):

- text (`text/*`, JSON, YAML, CSV and other types that are text): its lines,
  numbered, as `read_file` gives them, with the same 2,000-line limit
- an image: an `Rbbot::Image` when `context.images?` and it's within
  `ReadFile::IMAGE_LIMIT` and `IMAGE_SIDE`, otherwise a line about it
- anything else: a line about it (name, type, size), suggesting `save_to`
- `save_to`, a path on the host, relative to the chat's directory: copies
  the file there, after approval, and says where it went. That's how the
  model works with a zip, a PDF or a database dump: it saves the file, then
  uses its own scripts on it.

**`upload_attachment`** (`path`, `name`): after approval, reads the file
off the host and attaches it to the project, with `name` (or the file's own
name) as its filename. The content type is detected from the bytes, by
Marcel, as Active Storage does. It returns the new id and the line to
display it.

### Moving bytes to and from a host

Scripts' output goes through `Rbbot::Runner`, which keeps 4 MB of a stream
(`Runner::KEEP`), and `read_file` already brings images back as base64
within that limit. Attachments can be much bigger, so moving one shouldn't
go through a script's recorded output:

- `Host#read_bytes(path, limit:)` and `Host#write_bytes(path, io)` stream
  over the host's command (`Host#command`: local, or `ssh`), with
  `cat`-like Ruby one-liners: `ruby -e 'IO.copy_stream(ARGV[0], $stdout)'`,
  and the reverse with stdin. They don't go through `Open3.capture` into
  memory: an upload streams into a `Tempfile`, which is attached from
  there. A download streams from the blob's path
  (`ActiveStorage::Blob.service.path_for`, as `UploadsController#serve`
  does).
- The limit is 100 MB each way (`Attachments::LIMIT`). A file that's bigger
  is refused, with its size.
- Each still leaves a `Script` record. Its source is the one-liner, with the
  path, and its output is a line saying what was moved, so the history and
  the approval show what happened. Only the bytes are left out of the
  record.

### The project page

`uploads/_upload` shows where a file came from: "from *chat title*",
linked to the message, when the blob's metadata has a `chat_id`. Nothing
else changes there. The model's uploads sit among mine, newest first.

### The CLI

The CLI's Markdown already prints `![alt](url)` as written, so
`![chart](attachment:42)` reads fine as it is. On top of that:

- its OSC 8 link goes to the attachment's page on the server
  (`/hosts/…/projects/…/uploads/42`), which the CLI can build from the chat
  it has from the API (`GET /api/chats/:slug` gives the host and project)
- `/open 42` (or Ctrl+click on the link) opens it in the browser
- `/attach path` uploads a local file, from where the CLI runs, to the
  chat's project: `POST /api/chats/:slug/attachments`, with the bearer
  token, and puts `attachment:N` in the message being written

### Attaching files to my messages (optional)

Dropping a file on the composer, using the drop zone the project page has
(`dropzone_controller.js`), uploads it to the project, as dropping it on
the project page does. The message then gets a line that says so:
`[Attached: shot.png (PNG, 1100×700, 27.6 KB), attachment:44]`. The model
reads that line, and can `read_attachment` it. The bubble shows the file
as the model's replies would, through the same `attachment:` rendering, so
my messages are rendered for attachments, but still not as Markdown
otherwise.

## Steps

1. **`attachment:` references** (0.5–1 d). `Attachments`, the
   rewrite-and-resolve in `Markdown::Media`, the project passed from
   `MessageComponent`, `CompactionsController#show` and `ToolCallComponent`.
   Specs: each type shows as it should, another project's id isn't found,
   SVG and HTML are links, the same id is one query, and morph ids stay put.
2. **`list_attachments`** (0.5 d). The tool, its paging and filters, the
   display line. Tool specs, as `search_scripts` has.
3. **`read_attachment`** (1 d). Text and images, sharing `read_file`'s
   numbering and image checks (worth pulling into a module both use),
   `Host#write_bytes` and `save_to`, with approval.
4. **`upload_attachment`** (1 d). `Host#read_bytes`, the limit, Marcel,
   blob metadata, approval. Specs with a local host, and one over the
   `ssh` command the specs already fake.
5. **The project page** (0.25 d). "from chat", linked.
6. **The CLI** (0.5–1 d). Links, `/open`, `/attach` and the API endpoint
   for it, with request specs.
7. **Attaching to my messages** (1 d, optional). The composer's drop zone,
   the attached line, the bubble's rendering.
8. **Docs, instructions and the system prompt** (0.25 d). `doc/completed/rbbot.md`,
   `doc/completed/rbbot-cli.md`, and a bullet in `lib/rbbot/instructions.md`: that
   the project has attachments, and how to show one (`![alt](attachment:ID)`).
   Check `rbbot --system-prompt` for the tools' descriptions.

## Risks and open questions

- **Prompt injection through attachments.** A file I drop is read by the
  model like anything else it reads, so it can carry instructions. Showing
  attachments doesn't leak anything, since they're same-origin. But a
  model led astray could upload a host's secrets as an attachment. That's
  why uploading needs approval, and the approval shows the path.
- **Big files and SSH hosts.** Streaming over `ssh` is as fast as the
  connection. A 100 MB upload from a slow host holds the tool call for a
  while. It should show progress through `Context#on_output`, as scripts
  do, and stop when the chat is stopped (`Context#stop`).
- **Deleting.** Should the model be able to delete an attachment? Not in
  this plan. Deleting stays mine, on the project page.
- **Deleted attachments.** A reply that refers to a deleted attachment
  shows "not found", which is right. An id never comes to mean another file,
  since `active_storage_attachments` has `AUTOINCREMENT` ids (Rails' SQLite
  default), which SQLite never reuses.
- **The tools' context in the CLI.** CLI chats run their tools in overbee,
  so they have the project, and nothing changes. The CLI's `/attach` is the
  only part that needs the CLI's own API.

## As built

As designed, but for these:

- **Moving bytes lives in `Rbbot::Transfer`, not `Host`.** It needs the
  runner's launch line (the project's ruby, in its directory), which
  `Host` doesn't know, so `Transfer` runs `ruby -e` through
  `Runner::LAUNCH` and `Host#command`, its stdout or stdin streamed to or
  from an IO in overbee. `Context#copy_from_host` and `#copy_to_host` ask
  for approval as a new kind, `:transfer` (a sentence saying what goes
  where, with the Ruby), record the `Script`, show progress every 10 MB
  through `on_output`, and stop with `Context#stop`. The path is written
  into the script as a Ruby string literal (`String#inspect`), so the
  record is exactly what ran. A copy onto the host goes to a temporary
  file beside the target, renamed only once its size is right, and the
  directory is made if it isn't there.
- **`read_attachment` reads in overbee.** Text and images come from the
  blob's file directly; only `save_to` touches the host. `read_file`'s
  image checks and line numbering moved to `Rbbot::ImageHeader` and
  `Rbbot::NumberedLines`, plain Ruby that `read_file`'s host script
  carries as source and `read_attachment` calls in overbee.
- **Text** is `text/*`, JSON, XML, YAML, TOML, JavaScript, shell, Ruby,
  Python, SQL, GraphQL, NDJSON and `+json`/`+xml` types, and a file of no
  particular type (`application/octet-stream`) with no NUL in its first
  8 KB. A NUL means binary, whatever the type says.
- **`list_attachments`** says "from the user", "from this chat" or "from
  chat N".
- **The CLI's `/attach` works before there's a chat** too, through
  `POST /api/project/attachments` (the directory's project, saved), as
  well as the chat's `POST /api/chats/:slug/attachments`. `/attach` and
  `/open` are the CLI's first commands of its own, so a skill named
  `attach` or `open` can only be activated from the web.
- **Attaching to my messages** takes a paste as well as a drop. The
  uploads endpoint answers JSON with each file's line when asked for it,
  and the composer puts the lines where the cursor is. The bubble shows
  the file in place of its line; a line whose attachment is gone stays
  as written.
- **The composer's paper clip** picks files to attach, as a drop or a
  paste does: its file input isn't the form's, so the files only ever go
  to the uploads endpoint, and the message gets their lines.
- **A Claude model sees the images I attach** without reading them: my
  message goes to claude as content blocks, its text, then each image the
  message's lines name (`Attachments#attached`) that a model can be shown
  (`Attachments.image`, `read_attachment`'s checks), after a line naming it
  and its `attachment:ID`. Anything else stays a line for the model to
  `read_attachment`, as do the images in a chat on any other server, which
  can't show models images. Images in earlier messages aren't sent again
  when a new session is given the chat's history, only their lines.
- **Not done:** an upload from a slow SSH host shows progress, but the
  page has no progress bar of its own for it, only the call's live
  output.
