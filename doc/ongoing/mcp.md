# MCP servers in rbbot

rbbot as an MCP client: remote MCP servers, configured once in overbee and
offered to every model as rbbot tools, with their resources, prompts,
elicitation and sampling. That means Ollama's, OpenRouter's, and Claude's
through `claude -p` (see `../completed/claude_too.md`), which gets them from rbbot's own
MCP server, `Rbbot::McpServer`, like any other rbbot tool.

Status: ongoing. A first cut is built, enough for N2's server, and in use
on nax: connectors over streamable HTTP, signing in with OAuth (the pasted loopback callback) or a
header, tools with policies, approval, and a chat's connectors. See As
built, at the end, for what's in and what isn't yet. It replaces
`mcp_connectors.md`, which planned tools alone, for Atlassian.

## Progress

The phases are described under Phases.

- [ ] 1. Connectors with a header (built, but for what As built lists as not yet; monday untried)
- [x] 2. OAuth, with the pasted loopback callback: N2 works (overbee's own callback and the client metadata document wait for a server that takes them)
- [ ] 3. Resources for the model
- [ ] 4. Resources in the composer
- [ ] 5. Prompts
- [ ] 6. Elicitation
- [ ] 7. Sampling
- [ ] 8. Later: stdio, listening between replies, searching tools on demand

## Scope

- **The servers to start with**: N2's (`https://mcp.n2pub.com/mcp`) and
  monday's (`https://mcp.monday.com/mcp`). A phase is done when it works
  with each of them that offers what it adds.
- **Not Atlassian.** `acli` is installed and signed in on the hosts, and
  models use it from `execute_ruby` like any command, with a skill to say
  how if they need one. Its MCP server, and the org admin's domain list and
  API-token settings that gate it, are out of this plan. Nothing here rules
  it out later: it's an HTTP server with OAuth, as N2's is.
- **All of MCP a client uses**: tools, resources and resource templates,
  prompts, completion, elicitation and sampling. Roots aren't offered (see
  Where the client runs).
- **Two features this needs that aren't built** get plans of their own, which
  block phases of this one (see Plans this depends on): a richer command
  input in the chat's composer, and a structured way to ask me questions.

## Why in rbbot

The other way was Claude Code's own connectors, set up in claude.ai and
passed through to Claude in rbbot. That works only for Claude, needs Claude
Code's lockdown loosened, and leans on behavior Claude Code doesn't
document. In rbbot instead:

- **Every model gets them,** since a connector's tool is an rbbot tool.
- **One path.** Approval, Run and Reject, auto-run, `ToolCall` records and
  Stop work as they do for scripts. Nothing is recorded from someone else's
  stream.
- **Claude stays locked down.** `claude -p` keeps `--strict-mcp-config` and
  `ClaudeReply#check_init`, and sees connector tools as
  `mcp__rbbot__<tool>`.
- **The cost**: connectors are set up again in overbee, not carried over
  from claude.ai, and overbee does the sign-in and keeps the tokens.

## Where the client runs

On overbee's own machine (nax, in production), in the reply's job, not on
the project's host. An MCP server needs nothing from the host that the
model's arguments don't already carry, and the tokens stay in overbee's
database rather than on a host where every script could read them.

What that implies:

- **For remote servers, nothing.** N2's and monday's are HTTPS services. They
  answer the same wherever the request comes from.
- **Requests come from nax's address.** A server with an IP allowlist (as
  Atlassian's API tokens have) has to allow nax's.
- **Sign-in goes through overbee's address,** `https://overbee.mrks.io`. A
  server that only takes loopback redirects, as N2's does, needs the pasted
  callback (see Signing in).
- **A stdio server would run on nax,** and see nax's files, not the
  project's. That's fine for one that wraps a hosted service, and wrong for
  one that works on local files (filesystem, git, a browser, SQLite). Those
  would have to run on the project's host, through `HostCall` or the
  Resident's process, a different design, left for later. For the same
  reason overbee offers no roots: nax's paths mean nothing to the project.
- **The connection lives as long as the reply.** Elicitation and sampling
  arrive on it in the middle of a call, which matters for how RubyLLM's
  chats wait for me (see Elicitation).

## The servers

### N2

- **URL**: `https://mcp.n2pub.com/mcp`, streamable HTTP.
- **Tools**: five, all marked read-only: `list_tables`, `describe_table`,
  `run_query`, `explain_query`, `usage_stats`. Every database call names
  the `database` and the `environment`, as enums. No resources or prompts.
- **Sign-in**: OAuth. The server is its own authorization server, with
  Google behind it: a 401 names its protected-resource metadata, and
  `/.well-known/oauth-authorization-server` gives `/authorize`, `/token`
  and `/register`, PKCE S256 only, `token_endpoint_auth_method` `none`,
  scopes `openid email`, and `authorization_response_iss_parameter_supported`.
- **The catch**: `/register` refuses any redirect URI but `http://localhost`,
  `127.0.0.1` or `[::1]` (any port). overbee registers
  `http://127.0.0.1:53682/mcp/oauth/callback`, and I paste the URL the
  browser lands on back into overbee (see Signing in). N2's server stays as
  it is: it won't allow overbee's public address.
- **Policies to start with**: everything on Allow except `run_query` and
  `explain_query` on Ask, at first. The server's grants and leak scan are
  the real boundary; Ask is for seeing what models do with it.

### monday

- **URL**: `https://mcp.monday.com/mcp`, streamable HTTP.
- **Tools**: monday's set (boards, items, updates, docs, forms and so on),
  which the server lists. Its "Dynamic API Tools" (`all_monday_api`, any
  GraphQL query or mutation) are an option of the npm package; whether the
  hosted server offers them is something to look at once connected.
- **Sign-in, first**: a personal API token (monday's profile menu,
  Developers, My access tokens), sent as `Authorization: Bearer <token>`,
  which the hosted server takes.
- **Sign-in, later**: OAuth. Its protected-resource metadata names
  `https://auth.monday.com/mcp`, with Dynamic Client Registration, PKCE and
  refresh. monday's README says OAuth wants the Monday MCP app installed
  from its marketplace, which may need the account's admin.
- **Resources and prompts**: unknown until connected. Phase 1 records what it
  lists.
- **Policies to start with**: the reads on Allow, the writes on Ask.

### A test server

The `mcp` gem's `MCP::Server`, mounted as a Rack app in the specs, with
every feature this plan uses, since neither real server offers all of them
(see Testing).

## The `mcp` gem

`mcp` 1.12, the official Ruby SDK, has a client for all of it:

- **`MCP::Client`**: `connect`; `tools`, `call_tool`; `resources`,
  `resource_templates`, `read_resource`; `prompts`, `get_prompt`;
  `complete`; `ping`; pagination; cancellation, sending
  `notifications/cancelled`.
- **Transports**: `MCP::Client::HTTP` (streamable HTTP, with SSE replies,
  sessions, reconnection, and a standalone listening stream for the server's
  requests) and `MCP::Client::Stdio`.
- **The server's requests**: `on_elicitation`, `on_sampling`, `on_roots`.
- **OAuth**: `MCP::Client::OAuth::Provider` does discovery (including the
  older form, without protected-resource metadata), Dynamic Client
  Registration or a Client ID Metadata Document, PKCE, the RFC 9207 `iss`
  check, the token exchange and refresh, over storage we give it. In a web
  application it stops after building the authorization URL, keeps a pending
  authorization in that storage, and the request the redirect comes back to
  finishes it with `Flow#finish!`. Its redirect URI must be HTTPS or a
  loopback `http://` URL.
- **Its one dependency** is `json_schemer`.

What it doesn't do, and what that means here:

- **Stdio reads replies on the calling thread,** skipping lines that aren't
  its reply. Two requests at once on one connection would take each other's
  replies, so a stdio connection is used by one call at a time (a mutex
  in the client).
- **Over stdio, the server can't ask anything** but ping, and notifications
  are dropped. Elicitation and sampling are HTTP only, until we need them
  over stdio.
- **Notifications over HTTP** (`list_changed`, progress, logging) aren't
  surfaced either. The tools are a snapshot per reply anyway (see Tools in
  chats), and Refresh lists them again.

So no client of our own; `McpServer` stays the hand-written server it is.

## Core concept

- **A connector** is an MCP server overbee connects to: a name, a URL (and,
  later, a command), and how it signs in: nothing, a header, or OAuth. The
  word is claude.ai's, so it's what the UI says.
- **Its tools** are listed from the server, kept on the connector, and each
  given a policy: Off, Ask or Allow. New tools start Off, as new models do.
- **Its resources and prompts** are listed the same way, for the model and
  for me.
- **A chat** has connectors chosen for it, starting from its project's. Their
  tools that aren't Off are rbbot tools in that chat, named after the
  connector.
- **A call** is asked about first, unless its tool is Allowed, then sent to
  the server. The result is what the model reads, and the call is a
  `ToolCall` like any other.

## The pieces

### Connectors

`Connector`, an Active Record model, and a Connectors page, `/connectors`,
linked from the account menu beside Models, laid out as Models is: the
connectors on the left, the chosen one's settings and tools on the right.

- **Fields**: `name`, `slug` (for tool names, from the name: `n2`),
  `transport` (`http`, and `stdio` later), `url`, `auth` (`none`, `header`
  or `oauth`), `headers` (encrypted, for a token), the OAuth state
  (`oauth_client`, `oauth_tokens`, `oauth_pending`, encrypted), `status`
  (`connected`, `needs_sign_in`, `failed` with `error`), `server_info`
  (name, version, instructions, capabilities), `tools`, `resources`,
  `resource_templates` and `prompts` (the server's lists, JSON),
  `tool_policies` (`{ name => off | ask | allow }`), and `refreshed_at`.
- **Adding one** connects, sends `initialize` and the lists, and keeps them.
  A server that answers 401 needs signing in: with `auth` OAuth, the page
  shows Sign in. One that can't be reached isn't saved, and the form says
  why, as a model server's does.
- **Changing the URL** forgets the tokens and the client registration, so
  they're never sent to another server.
- **Tools** are listed with their names, titles, descriptions and hints
  (`readOnlyHint`, `destructiveHint`), each with its policy, and a filter
  box. **Reads to Ask** and **Reads to Allow** set every tool with
  `readOnlyHint` at once. Each tool shows roughly what its schema costs in
  tokens, and the connector shows the total of those that are on, since
  they're in every request, which matters most for small local models.
- **Refresh** lists everything again. A new tool is Off. One that's gone is
  marked missing, keeping its policy in case it comes back.
- **The server's `instructions`**, from `initialize`, are shown, and go into
  the prompt (see The prompt).

### Signing in

**A header**: the connector's `headers`, such as monday's
`Authorization: Bearer <token>`, sent on every request. Encrypted, and
never shown again once saved, as a model server's key isn't.

**OAuth**, with the gem's `MCP::Client::OAuth::Provider`:

- **Storage**: `Connector::OAuthStorage`, on the connector's encrypted
  columns: `tokens`, `save_tokens`, `client_information`,
  `save_client_information`, and the pending authorization by `state`,
  which `delete_pending_authorization` removes and returns in one UPDATE,
  and which expires after the gem's maximum age.
- **Client metadata**: `client_name` "overbee", the redirect URI,
  `authorization_code` and `refresh_token` grants, `code` responses, and
  `token_endpoint_auth_method` `none`.
- **The redirect URI**, chosen per connector:
  - **overbee's**, `https://overbee.mrks.io/connectors/oauth/callback`, the
    default. The callback, a GET that's a top-level navigation and so
    carries the session cookie, finishes the flow and goes back to the
    connector's page. Reached only through the public name, since the gem
    takes only HTTPS or loopback, so not from `http://nax:3336`.
  - **Loopback**, `http://127.0.0.1:53682/mcp/oauth/callback`, for servers
    that take nothing else, as N2's. After signing in, the browser is sent
    there and shows an error page, since nothing listens there. The
    connector's page says to expect that, and has a box for the URL in the
    address bar. overbee reads `code`, `state` and `iss` from it, and
    finishes the flow as the callback does. The `state` ties it to the
    pending authorization, so a pasted URL from anything else fails. The
    paste is the only way: no local relay or listener catches the redirect.
- **Each instance signs itself in.** The code in the redirect is useless
  without the PKCE verifier the instance that started the flow keeps, so
  only that instance can finish it. An overbee run locally that needs a
  connector signs in on its own, and keeps its own tokens. Nothing copies
  tokens or registrations between instances.
- **A Client ID Metadata Document** at
  `https://overbee.mrks.io/connectors/oauth/client.json`, for servers that
  support them instead of registration. The gem uses it when the server says
  it can.
- **Sign in** is a button on the connector, which starts the flow and
  sends the browser to the authorization URL.
- **Refresh tokens** are used by the gem as needed. One that's refused
  (`invalid_grant`) marks the connector `needs_sign_in`, and a chat's call
  comes back to the model as an error saying I need to sign in again, with
  a link to the connector in the tool call.

### The client

`ConnectorClient`, around `MCP::Client` with the gem's HTTP transport (and
`Stdio` later), with the connector's headers or OAuth provider.

- **Per reply**: connected on the first use of a connector in a reply, and
  closed when the reply ends, so nothing stays open between messages, and a
  session the server dropped is just a new one next time. The context
  holds the reply's clients, and `Context#stop` closes them.
- **Timeouts**: a call has a minute by default, set per connector. Stop
  cancels the call (`notifications/cancelled`) and closes the connection,
  as it stops a script.
- **Errors**, from the transport, the server, or a result with `isError`,
  come back to the model as `Error: …`, as a bad tool call does, so the
  bad-call cap counts them.
- **Results**: MCP returns content blocks.
  - Text blocks are joined.
  - `structuredContent` is given as JSON when there's no text.
  - An image is an `Rbbot::Image` in a context that takes images, and a note
    of what it was otherwise.
  - An embedded resource is its text, or a note of its URI, type and size.
    A resource link is its URI, name and description, which the model can
    read with `read_mcp_resource`.
  - Past 64 KB a result is cut, and says so.

### Tools in chats

- **`Rbbot::ConnectorTool < Rbbot::Tool`**, one per tool that isn't Off,
  built from the connector's list:
  - `name` is the slug and the tool's name (`n2_run_query`), with anything
    but letters, digits, `_` and `-` as `_`, and at most 52 characters, so
    Claude's `mcp__rbbot__` prefix still fits its limit of 64. A longer one
    is cut and given a short hash.
  - `description` is the connector's name and the tool's description.
  - `parameters` is the tool's `inputSchema`, without `$schema` and the
    other keys some providers refuse.
  - `concurrent?` is the tool's `readOnlyHint`, so Claude Code runs reads at
    once.
- **`Rbbot::Tool#name`** comes from the instance, not just the class, so one
  class can be many tools.
- **`Rbbot::Tools.available(context)`** adds the chat's connector tools to
  the tools in `lib/rbbot/tools/`, and `Tools.find` and `Tools.call` work
  on them unchanged. So RubyLLM's chats (through `RubyLlmTool`) and
  Claude's (through `Rbbot::McpServer`) both get them with nothing more.
  `Tools.named` stops requiring a file, so a prompt can name a connector's
  tool.
- **A snapshot per reply**: the context builds the connector tools once, at
  the start of a reply, from the connectors' stored lists, without
  connecting. `ClaudeReply` checks Claude Code's tools at init against that
  list, and `McpServer`'s `tools/list` gives the same one.
- **`call`** asks for approval unless the tool is Allowed, through
  `context.request_approval(:connector, …)` with the connector, the tool and
  the arguments. The question is "Call N2's run_query?" with the arguments
  as JSON (`RubyLlmTool.question` gets that kind). Nothing is sent before
  the answer, so RubyLLM's running a call again from the top once it's
  answered is safe, as it is for a script.
- **Auto-run** approves scripts and edits, which run on my own machines. A
  connector reaches someone else's service, often a shared one at work, so
  Ask still asks on auto-run. Allow is what skips it.
- **Records**: the call's `ToolCall` keeps its name, arguments and result,
  as now. There's no `Script`, since nothing ran on a host.
  `ToolCallComponent` shows the connector, the tool, the arguments as
  highlighted JSON, and the result.
- **The settings page's tool switches** (`ContextToggle`) are for rbbot's own
  tools. Connector tools have their policies instead.

### Resources

For the model:

- **`list_mcp_resources`**, an rbbot tool in chats with a connector that
  has resources or templates: the connector, and optionally a filter. It
  gives the resources' URIs, names, descriptions, types and sizes, and the
  templates with their arguments. Served from the stored lists, with a
  `refresh` argument to ask the server again.
- **`read_mcp_resource`**: the connector and a URI (a template filled in, or
  one from a list or a resource link). Text is given as it is; a blob is an
  `Rbbot::Image` where it's an image the context takes, and otherwise a note
  of its type and size, with an option to save it as a project attachment
  the model can then work with from Ruby.
- **Approval**: reading is reading, but it's still someone else's data
  leaving for a model provider. Each connector has a resources policy, Ask
  or Allow, Allow by default.
- **These are two tools in all**, not two per connector, so they don't add
  schemas per server. The connector is an enum of the chat's connectors
  that have resources.

For me, in the composer:

- **Attach a resource**, beside attaching a file: a picker of the chat's
  connectors' resources, and their templates with argument fields, using
  `completion/complete` as I type. The resource is read when the message is
  sent and goes in as an attached part of the message, as `[Attached: …]`
  does for an upload, its text inline up to a limit, and otherwise saved as
  an upload.
- **The picker** is part of the composer plan (see Plans this depends on);
  a plain picker without completion can come first.
- **Subscriptions** (`resources/subscribe`) aren't used: nothing stays
  connected between replies to hear about changes.

### Prompts

- **Slash commands** in the composer, as `/skill` is for skills now
  (`ChatReply#activate_typed_skill`): `/n2:prompt_name`, named by the
  connector's slug.
- **Arguments**: a prompt's arguments are fields, required or not, with
  `completion/complete` as I type. That's the composer plan's command input.
- **Sending one** calls `prompts/get` and puts its messages into the chat:
  user messages as mine, assistant messages as the model's, and embedded
  resources and images as they are in Resources. The model then replies to
  the last of them. The chat shows that they came from the prompt, and which
  arguments it was given.
- **Not offered to the model** as skills or tools. Prompts are for me to
  choose, as MCP intends.

### Elicitation

A server asking me something in the middle of a tool call: a message and a
flat JSON Schema of what it wants (strings, numbers, booleans, enums), or,
in URL mode, a page to visit.

- **The question shows in the chat** on the call, as approval does: a form
  built from the schema, with Accept, Decline and Cancel, as MCP's
  `action`s. URL mode is a link to open and Done. This is the structured
  questions plan's form (see Plans this depends on).
- **The call waits** in the HTTP listener's handler, which holds the
  reply's thread until I answer. That's how `ClaudeReply`'s approvals wait,
  and it works there. RubyLLM's chats don't wait: the job ends and a new one
  replays the round once I answer. A replay would call the tool again,
  which would ask again, so for an elicitation the RubyLLM reply waits in
  its job as Claude's does, with the same long timeout, and Stop ends it
  with Cancel.
- **The capability is offered** in `initialize` only from phase 6 on, so
  servers don't ask before overbee can answer.

### Sampling

A server asking the model for a completion, during a call.

- **Approved first**, always: the request's messages, system prompt and
  `maxTokens`, shown on the call, with Run and Reject. A sampling request
  spends my tokens and can carry anything, so there's no Allow to start
  with.
- **The chat's model** answers it, with no tools, through RubyLLM for
  RubyLLM's chats, and for Claude's chats through a one-off `claude -p` as
  `ClaudeCli` runs for titles. The server's `modelPreferences` are noted on
  the question but not followed.
- **The tokens are counted** on the call, and shown with its result.
- **It waits** as elicitation does.

### Which connectors a chat has

- **A project's connectors** are its default, kept on the project
  (`connector_ids`), set on the project page. A new chat starts with them.
- **A chat's own**, from a Connectors menu beside the model picker, kept on
  the chat (`connector_ids`).
- **Changing them mid-chat** changes the tools in the next reply. A RubyLLM
  chat sends its tools each request anyway, and a Claude chat starts
  `claude` each reply with rbbot's tools listed again.
- **Old calls** of a connector that's no longer chosen, or of a tool that's
  now Off, are written into their message as text when the conversation is
  rebuilt (`Message#to_llm`), so the model knows what was found without
  being shown a call of a tool it hasn't got.

### The prompt

A section on the chat's connectors in `instructions.md.erb`: each with what
it's for, its server's `instructions`, and that its tools are for that
service and Ruby is for everything on the computer. The instructions now say
to do everything with `execute_ruby`, which would steer the model away from
them.

### What comes back is untrusted

A monday item, a query result or a prompt from a server can carry text meant
to steer the model. What stands between that and my machines is the
approval of scripts, which is one more reason Ask is the default for writes,
and to think twice about auto-run in a chat that reads from a connector. The
page never renders a connector's result, resource or prompt as anything but
escaped text, or Markdown run through the chat's usual sanitizing.

### Many tools

monday has dozens. If policies aren't enough, a tool that searches a
connector's tools and loads them on demand, as Claude Code's ToolSearch
does, could come later. Not in this plan.

## Plans this depends on

Two features that aren't built, each worth a plan of its own, since each is
useful without MCP:

- **`composer.md`: a command input.** Slash commands with structured
  arguments: a menu as I type `/`, fields for a command's arguments, required
  or not, completion from the server as I type, and pickers for things to
  attach. Skills (`/skill`) move onto it. Blocks phase 5 (prompts) and the
  template fields and completion in phase 4.
- **`questions.md`: structured questions.** A way for something to ask me a
  question with a form and get structured answers back, while a reply
  waits: built from a flat JSON Schema, shown on a tool call, answered with
  Accept, Decline or Cancel, and a way for a RubyLLM reply to wait in its job
  for it. The model could use it too, through an `ask_user` tool, which is
  the plan's own reason to exist. Blocks phase 6 (elicitation), and sampling's
  waiting in phase 7.

## Changes, by file

| Where | What |
| - | - |
| `Gemfile` | `mcp` |
| `db/migrate/` | `connectors`; `chats.connector_ids`; `projects.connector_ids` |
| `app/models/connector.rb` | New: the connector, its lists and policies, refresh |
| `app/models/connector/oauth_storage.rb` | New: the gem's OAuth storage, on the record |
| `app/models/connector_client.rb` | New: connecting, the lists, calls, reads, prompts, the server's requests; results as text |
| `lib/rbbot/connector_tool.rb` | New: a connector's tool as an rbbot tool |
| `lib/rbbot/tools/list_mcp_resources.rb`, `read_mcp_resource.rb` | New: resources for the model |
| `lib/rbbot/tool.rb` | `name` from the instance |
| `lib/rbbot/tools.rb` | `available` adds the context's connector tools; `named` without a file |
| `lib/rbbot/context.rb` | The reply's connector tools and clients, closed by `stop` and at the end; `:connector`, `:elicitation` and `:sampling` approvals |
| `lib/rbbot/ruby_llm_tool.rb` | Questions for those kinds |
| `lib/rbbot/instructions.md.erb` | The connectors section |
| `app/models/chat_reply.rb`, `claude_reply.rb` | Closing the clients; waiting in the job for an elicitation or sampling |
| `app/models/message.rb` | `to_llm` writes calls of tools a chat no longer has as text |
| `app/controllers/connectors_controller.rb`, `connector_oauth_controller.rb` | New: the page, Sign in, the callback and the pasted callback, the client metadata document |
| `app/views/connectors/`, `app/components/` | The page; the Connectors menu; connector calls, elicitations and sampling in `ToolCallComponent` |
| `config/routes.rb` | `/connectors`, `/connectors/oauth/callback`, `/connectors/oauth/client.json` |
| `app/views/architecture/` | The client beside the server, and the trust table's row for connectors |
| `doc/completed/rbbot.md` | Tools, Decisions, and an "As built" section once built |

## Testing

- **A test MCP server**: the `mcp` gem's own `MCP::Server`, mounted as a
  Rack app in the specs, with tools (one read-only and one not, one that
  returns `isError`, one that's slow, one with a long result, one with an
  image, one with a resource link), resources and a template with
  completion, a prompt with arguments, and a tool that elicits and one that
  samples.
- **OAuth**: discovery, registration, the token and refresh endpoints
  stubbed with WebMock, through Sign in, the callback, the pasted loopback
  callback (and one with the wrong `state`), a refresh, and a refused
  refresh.
- **Specs**: listing and refreshing, policies, the names (sanitized, cut to
  52 with a hash), approval (Ask, Allow, Ask on auto-run, Reject), results
  (text, structured, an image, a resource link, cut short, an error), Stop
  during a slow call, a chat whose connectors change, a project's default,
  `to_llm`'s text for a call of a tool the chat hasn't got, a URL change
  forgetting the tokens, the Claude path's init check with connector tools,
  resources read by the model and attached by me, a prompt sent, an
  elicitation answered, declined and stopped, and a sampling run and
  rejected.
- **By hand**: each phase with N2 and monday, from a chat on an OpenRouter
  model and one on Claude: N2's tables and a query; monday's boards, an
  item, and an update posted with Ask.

## Phases

1. **Connectors with a header**: the records, the client, the page, the
   lists, policies, `ConnectorTool`, approval, results, records, the
   Connectors menu and project defaults, the prompt section, `to_llm`.
   Against the test server and monday with a token. Note what monday lists
   for resources and prompts.
2. **OAuth**: the storage, Sign in, the callback, the pasted loopback
   callback, refresh, the client metadata document. Done when N2 works.
   monday on OAuth too, if its marketplace app can be installed.
3. **Resources for the model**: `list_mcp_resources`, `read_mcp_resource`,
   resource links in results.
4. **Resources in the composer**: a plain picker first; template fields and
   completion once `composer.md` has its command input.
5. **Prompts**: once `composer.md` is built.
6. **Elicitation**: once `questions.md` is built.
7. **Sampling**: after elicitation, with the same waiting.
8. **Later**: stdio connectors, on nax for servers that wrap a service, and
   on the host for servers that work on its files; listening between
   replies for `list_changed` and resource updates; searching tools on
   demand.

Claude's chats get the tools and resources with nothing more to do, since
they're in `Rbbot::Tools.available`, which `Rbbot::McpServer` lists. Prompts,
elicitation and sampling each need `ClaudeReply`'s side done with
`ChatReply`'s.

## Open questions

- **Searching results.** Search covers messages and scripts, so what a
  connector returned isn't searchable. Index tool calls' results too? Answer: yes, index results.
- **Sampling's model.** The chat's model, or one set per connector, such as
  a cheap one? Answer: Default to chat's model, but allow an override per connector.
- **Elicitation over stdio.** The gem doesn't do it. Worth adding upstream
  when stdio connectors come? Answer: We'll see how well our solution works and then decide.

## As built

The first cut, for N2's server (`https://mcp.n2pub.com/mcp`), which has
five read-only tools and signs in with OAuth, taking only loopback
redirects. Phases 1 and 2, less what N2 doesn't need yet.

- **`mcp` 1.15**, the gem: `MCP::Client` over `MCP::Client::HTTP`, its
  OAuth `Provider` and `Flow`. The handshake is the legacy `initialize`,
  as Claude Code's is.
- **`Connector`**: name, slug, URL, `auth` (`oauth`, `header` or `none`),
  the header's name and value, and the OAuth client, tokens and pending
  authorizations, all encrypted, `status`, `server_info`,
  `instructions`, `tools` and `tool_policies`. Changing the URL forgets
  the sign-in. New tools are off; a tool the server stops listing is kept,
  marked missing, with its policy.
- **`Connector::OauthStorage`** (Zeitwerk's spelling) is the gem's
  storage, on the record, read afresh and written under its lock, and
  starts and finishes the flow. Only the loopback redirect,
  `http://127.0.0.1:53682/mcp/oauth/callback`, is built: Sign in opens the
  server's authorization page in a tab, and the address it lands on is
  pasted into the connector's page. overbee's own HTTPS callback and the
  Client ID Metadata Document are left for a server that takes them.
- **`ConnectorClient`** connects on first use, a minute a request, one
  request at a time, and maps everything that goes wrong to an `Error`
  for people, or `SignInNeeded`. Refresh tokens are the gem's to use; one
  that's refused leaves the connector `needs_sign_in`.
- **`Rbbot::ConnectorTool`**: named `<slug>_<tool>`, cut to 52 with a
  hash; the server's `inputSchema` without `$schema`, `$id` and
  `$comment`; `concurrent?` from `readOnlyHint`. Its policy is read afresh
  at each call. Results are the text blocks joined, `structuredContent` as
  JSON when there's no text, a note of images, audio and resources,
  `Error: ` before an `isError` result, and cut at 64 KB.
- **`Rbbot::Context`** builds the chat's connector tools once a reply,
  keeps one `ConnectorClient` per connector, cancels them on Stop and
  closes them when the reply ends (`ChatReply#run`). `:connector` is in
  `ASKED_ON_AUTO`.
- **A chat's connectors** (`chats.connector_ids`) are chosen from a
  Connectors menu beside Auto, on the new chat page and a chat's own. A
  project's (`projects.connector_ids`) are the ones its last new chat was
  given, which a new chat starts with, however it's made.
- **The Connectors page**, `/connectors`, from the account menu: the
  connectors and Add on the left; the chosen one's sign-in box, its
  server's instructions, and its tools on the right, each with Off, Ask
  and Allow, a filter, Reads to Ask and Reads to Allow, and roughly what
  each schema costs in tokens.
- **The prompt**: a Connectors section from `Rbbot::SystemPrompt`, after
  rbbot's instructions, with each connector's tools and its server's
  instructions.

Not yet: resources and prompts (phases 3 to 5), elicitation and sampling
(6 and 7), images shown to the model, stdio, `Message#to_llm` writing
calls of tools a chat no longer has as text, `ToolCallComponent` naming
the connector, search over connector results, a per-connector timeout,
and overbee's HTTPS callback.

Tried by hand against N2's real server, from a Claude chat (Haiku, through
`claude -p`) and an Ollama one (qwen3.6, through RubyLLM): listing, a
`run_query` on Ask that waited for Run with Auto on, its result, and an
error result. Signing in reached N2's own consent page with overbee's
registration; the Google step needs a person, so the code exchange and
refresh are covered by specs against stubbed endpoints.

Since then, on nax: I've signed in to N2 for real, and as of 2027-01-01 the
connector's connected, and chats have called four of its five tools, 32 times.
