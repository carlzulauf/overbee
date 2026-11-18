# MCP connectors

rbbot as an MCP client: remote MCP servers, Atlassian's above all, for Jira
and Confluence at work, configured once in overbee and offered to every
model as rbbot tools. That means Ollama's, OpenRouter's, and Claude's through
the subscription (see `claude_too.md`), which gets them from rbbot's own MCP
server like any other rbbot tool.

Status: a plan. Nothing here is built yet, and step 0 decides whether
Atlassian needs it at all.

## Why in rbbot

The other way was Claude Code's own connectors, the ones set up in claude.ai,
passed through to Claude in rbbot. That works only for Claude, needs Claude
Code's lockdown loosened, and leans on behavior Claude Code doesn't document
(see "Claude's connectors" in `claude_too.md`). In rbbot instead:

- **Every model gets them,** since a connector's tool is an rbbot tool.
- **One path.** Approval, Run and Reject, auto-run, `ToolCall` records and
  Stop are what scripts have. Nothing is recorded from someone else's stream.
- **Claude stays locked down.** `claude -p` keeps `--strict-mcp-config` and
  its init check, and sees connectors as `mcp__rbbot__<tool>`.
- **The cost**: connectors are set up again in overbee, not carried over
  from claude.ai, and overbee does the sign-in (OAuth) and keeps the tokens.

## Step 0: can overbee reach Atlassian?

Atlassian's MCP server signs clients in with OAuth 2.1 and Dynamic Client
Registration, so there's no app to register. But at work, the org's admin
decides who may connect
([Control Atlassian MCP server settings](https://support.atlassian.com/security-and-access-policies/docs/control-atlassian-mcp-server-settings/)):

- **Domains.** An OAuth client is let in only from an allowed domain:
  "Atlassian supported domains" (a list Atlassian keeps, which the admin can
  turn off) and any the admin adds. claude.ai is presumably on it, since its
  connector works at work. `overbee.mrks.io` won't be. A client from a
  domain that isn't allowed can finish signing in and still have its tool
  calls fail
  ([SecureAuth](https://docs.secureauth.com/ai/integrations/resources/atlassian/)).
- **API tokens.** The admin can allow API tokens instead, which skip the
  domain list and are limited by the IP allowlist and the token's scopes. A
  personal token goes as `Authorization: Basic <base64 of email:token>`
  ([Scalekit](https://www.scalekit.com/blog/atlassian-mcp-server)).

So before building anything:

1. **Ask**, or look: are API tokens allowed for the MCP server, and would
   the admin add `overbee.mrks.io`?
2. **Try the token**, if they're allowed: a script that sends `initialize`,
   `tools/list` and one read (`getAccessibleAtlassianResources`) to
   `https://mcp.atlassian.com/v1/mcp` (or `/v2/mcp`: sources disagree),
   with the header.
3. **Try OAuth**, if the domain might be allowed: the `mcp` gem's provider
   from a script, with overbee's callback, then the same read.
4. **Try a CLI** either way (see A CLI instead), since Jira's REST API with
   a personal API token doesn't go through the MCP server's settings at all.

What comes of it decides the steps: a token that works means connectors
without OAuth to start; a domain the admin adds means OAuth; neither means
a CLI, or Claude's connectors after all.

## A CLI instead

For Atlassian alone, this might be all that's needed, with no connector
code:

- **A CLI on the host**, used from `execute_ruby` as any command is:
  Atlassian's own CLI, `acli` (`acli jira workitem view`, `search`,
  `create`, signed in with an API token), or `jira-cli`. Or no CLI, and
  Jira's REST API from Ruby with `Net::HTTP` and the token.
- **A skill** in `lib/rbbot/skills/jira/` saying how: the commands, the
  site, JQL for my usual searches, and where the token comes from. Every
  model gets it, through `activate_skill`.
- **What's good**: it's built already. Scripts are approved, recorded and
  searchable, and it works with every model today.
- **What's not**: the token lives on the host, where every script can read
  it, as it would for anything I run there. Results are whatever the
  command prints. Confluence wants its own commands or calls. And a model
  writes a script for each lookup, where a connector's tool is one call
  with a schema.

If step 0 finds a token that works, the CLI is worth trying first, for a
week of real use, before building connectors for Atlassian. Connectors stay
worth building for servers with no CLI, and for tools that are better as
tools.

## Core concept

- **A connector** is an MCP server overbee connects to: a name, a URL (or,
  later, a command to run on nax), and how it signs in: nothing, a header,
  or OAuth.
- **Its tools** are listed from the server, kept on the connector, and each
  given a policy: Off, Ask or Allow. New tools start Off, as new models do.
- **A chat** has the connectors chosen for it. Their tools that aren't Off
  are rbbot tools in that chat, named after the connector.
- **A call** is asked about first, unless its tool is Allowed, then sent to
  the server. The result is what the model reads, and the call is a
  `ToolCall` as any other is.

## The pieces

### Connectors

`Connector`, an Active Record model, and a Connectors page, `/connectors`,
linked from the account menu beside Models, laid out as Models is: the
connectors on the left, the chosen one's settings and tools on the right.

- **Fields**: `name`, `slug` (for tool names, from the name: `atlassian`),
  `transport` (`http`, and `stdio` later), `url`, `auth` (`none`, `header`
  or `oauth`), `headers` (encrypted, for a token), the OAuth state
  (`oauth_client` and `oauth_tokens`, encrypted, see Signing in), `status`
  (`connected`, `needs_sign_in`, `failed` with `error`), `tools` (the
  server's list, JSON), `tool_policies` (`{ name => off | ask | allow }`),
  `in_new_chats`, and `refreshed_at`.
- **Adding one** connects, sends `initialize` and `tools/list`, and keeps
  the list. A server that answers 401 needs signing in: with `auth` OAuth,
  the page shows Sign in. One that can't be reached isn't saved, and the
  form says why, as a model server's does.
- **Changing the URL** forgets the tokens and the client registration, so
  they're never sent to another server. (The model servers' open question
  about a key going to a new URL, answered this way here.)
- **Tools** are listed with their names, titles, descriptions and the
  hints MCP gives them (`readOnlyHint`, `destructiveHint`), each with its
  policy, and a filter box. **Reads to Ask** and **Reads to Allow** set
  every tool with `readOnlyHint` at once, since Atlassian has dozens.
  Each tool shows roughly what its schema costs the model in tokens, and the
  connector shows the total, since every tool that's on is in every
  request, which matters most for small local models.
- **Refresh** lists the tools again. A new one is Off. One that's gone is
  marked missing, keeping its policy in case it comes back.

### Signing in

The `mcp` gem (1.10, "the official Ruby SDK for Model Context Protocol
servers and clients") has what OAuth needs: `MCP::Client::OAuth::Provider`
does discovery, Dynamic Client Registration (or a Client ID Metadata
Document where the server takes one), PKCE, the token exchange and refresh,
over storage we give it. In a web application it stops after building the
authorization URL, keeps a pending authorization in that storage, and the
request the redirect comes back to finishes it with `Flow#finish!`.

- **Storage**: `Connector::OAuthStorage`, on the connector's encrypted
  columns: `tokens`, `save_tokens`, `client_information`,
  `save_client_information`, and the pending authorization by `state`, which
  `delete_pending_authorization` removes and returns in one UPDATE, and
  which expires after the gem's maximum age.
- **The redirect URI** is `https://overbee.mrks.io/connectors/oauth/callback`.
  The gem takes only HTTPS or a loopback URL, so signing in works through
  the public name, not `http://nax:3336`.
- **Client metadata**: `client_name` "overbee", that redirect URI,
  `authorization_code` and `refresh_token` grants, `code` responses, and
  `token_endpoint_auth_method` `none`.
- **A Client ID Metadata Document** at
  `https://overbee.mrks.io/connectors/oauth/client.json`, served by
  overbee, lets a server that supports them know overbee by its domain
  rather than by a registration. Atlassian has announced support. If its
  admin's domain list is matched against the client's id, this is what
  makes adding `overbee.mrks.io` there mean something. Step 0 finds out.
- **Sign in** is a button on the connector, which starts the flow and
  redirects the browser to the authorization URL. The callback, a GET
  that's a top-level navigation and so carries the session cookie, finishes
  it and goes back to the connector's page, which lists its tools.
- **Refresh tokens** are used by the gem as needed. One that's refused
  (`invalid_grant`) marks the connector `needs_sign_in`, and a chat's call
  of it comes back to the model as an error saying I need to sign in again.

### The client

`ConnectorClient`, around `MCP::Client` with the gem's HTTP transport (and
`Stdio` later), with the connector's headers or OAuth provider.

- **Per reply**: connected on the first call of the connector's tools in a
  reply, and closed when the reply ends, so nothing stays open between
  messages, and a session the server dropped is just a new one next time.
- **Timeouts**: a call has a minute by default, set per connector, and
  Stop closes the connection, as it stops a script.
- **Errors**, from the transport, the server, or a result with `isError`,
  come back to the model as `Error: …`, as a bad tool call does, so the
  bad-call cap counts them.
- **Results**: MCP returns content blocks. Text blocks are joined,
  `structuredContent` is given as JSON when there's no text, and an image or
  resource is a note of what it was, since rbbot's models read text. Past
  64 KB a result is cut, and says so.

### Tools in chats

- **`Rbbot::ConnectorTool < Rbbot::Tool`**, one per tool that isn't Off,
  built from the connector's list: `name` is the slug and the tool's name
  (`atlassian_getJiraIssue`), with anything but letters, digits, `_` and `-`
  as `_`, and at most 52 characters, so Claude's `mcp__rbbot__` prefix still
  fits its limit of 64 (a longer one is cut and given a short hash).
  `description` is the connector's name and the tool's description.
  `parameters` is the tool's `inputSchema`, without `$schema` and the other
  keys some providers refuse.
- **`Rbbot::Tools.available(context)`** adds the chat's connector tools to
  the tools in `lib/rbbot/tools/`. `Tools.find` and `Tools.call` work on
  them unchanged, so RubyLLM's chats (through `RubyLlmTool`) and Claude's
  (through `Rbbot::McpServer`) both get them with nothing else to do.
- **`call`** asks for approval unless the tool is Allowed, through
  `context.request_approval(:connector, …)` with the connector, the tool and
  the arguments. The question is "Call Atlassian's createJiraIssue?" with
  the arguments as JSON. Nothing is sent before the answer, so RubyLLM's
  running a call again from the top once it's answered is safe, as it is
  for a script.
- **Auto-run** approves scripts and edits, which run on my own machines. A
  connector reaches someone else's service, often a shared one at work, so
  Ask still asks on auto-run. Allow is what skips it.
- **Records**: the call's `ToolCall` keeps its name, arguments and result,
  as now. There's no `Script`, since nothing ran on a host. The tool call
  shows the connector, the tool, the arguments as highlighted JSON, and the
  result.
- **The prompt** gets a section on the chat's connectors, each with what
  it's for, saying to use them for those services and Ruby for everything
  on the computer. The instructions now say to do everything with
  `execute_ruby`, which would steer the model away from them.

### Which connectors a chat has

- **Chosen per chat**, from a Connectors menu beside the model picker, kept
  on the chat (`connector_ids`). A new chat starts with the connectors
  marked `in_new_chats`.
- **The project could choose instead**, since Jira matters in work projects
  and not in others. That's a default a project could keep later (see Open
  questions).
- **Changing them mid-chat** changes the tools in the next reply. A RubyLLM
  chat sends its tools each request anyway, and a Claude chat starts
  `claude` each reply with rbbot's tools listed afresh.
- **Old calls** of a connector that's no longer chosen, or of a tool that's
  now Off, are written into their message as text when the conversation is
  rebuilt (`Message#to_llm`), so the model knows what was found without
  being shown a call of a tool it hasn't got.

### What comes back is untrusted

An issue's description, a comment or a page can carry text meant to steer
the model. What stands between that and my machines is the approval of
scripts, which is one more reason Ask is the default, and to think twice
about auto-run in a chat that reads from a connector. The page never
renders a connector's result as anything but escaped text.

## Atlassian

- **URL**: `https://mcp.atlassian.com/v1/mcp` (or `/v2/mcp`, which step 0
  settles). The older `/v1/sse` transport isn't supported.
- **Sign-in**: OAuth if the domain is allowed, or a header with an API
  token, whichever step 0 finds.
- **Its tools** start by asking which sites I can reach
  (`getAccessibleAtlassianResources`), and most take that site's
  `cloudId`. The prompt section can name the site, and its cloud id once
  it's known, so the model doesn't spend a call on it each chat.
- **Policies to start with**: the reads (`readOnlyHint`) on Ask, then on
  Allow once that's tiresome, and the writes left on Ask.

## Changes, by file

| Where | What |
| - | - |
| `Gemfile` | `mcp` |
| `db/migrate/` | `connectors`; `chats.connector_ids` |
| `app/models/connector.rb` | New: the connector, its tools and policies, refresh |
| `app/models/connector/oauth_storage.rb` | New: the gem's OAuth storage, on the record |
| `app/models/connector_client.rb` | New: connecting, `tools/list`, `tools/call`, results as text |
| `lib/rbbot/connector_tool.rb` | New: a connector's tool as an rbbot tool |
| `lib/rbbot/tools.rb` | `available` adds the context's connector tools |
| `lib/rbbot/context.rb` | The chat's connector tools, and a client per connector for the reply, closed by `stop` and at the end |
| `app/models/chat_reply.rb` | The prompt's connectors section; closing the clients |
| `app/models/message.rb` | `to_llm` writes calls of tools a chat no longer has as text |
| `app/controllers/connectors_controller.rb`, `connector_oauth_controller.rb` | New: the page, Sign in, the callback, the client metadata document |
| `app/views/connectors/`, `app/components/` | The page; the chat's Connectors menu; connector calls in `ToolCallComponent` |
| `config/routes.rb` | `/connectors`, `/connectors/oauth/callback`, `/connectors/oauth/client.json` |
| `doc/rbbot.md` | Tools, Decisions, and an "As built" section once built |

## Testing

- **A test MCP server**: the `mcp` gem's own `MCP::Server`, mounted as a
  Rack app in the specs, with a few tools, one read-only and one not, one
  that returns `isError`, one that's slow, and one with a long result.
- **OAuth**: discovery, registration, the token and refresh endpoints
  stubbed with WebMock, through Sign in, the callback, a refresh, and a
  refused refresh.
- **Specs**: listing and refreshing tools, policies, the names (sanitized,
  cut to 52 with a hash), approval (Ask, Allow, Ask on auto-run, Reject),
  results (text, structured, an image, cut short, an error), Stop during a
  slow call, a chat whose connectors change, `to_llm`'s text for a call of
  a tool the chat hasn't got, and a URL change forgetting the tokens.
- **By hand**: Atlassian at work, from a chat on an OpenRouter model and
  one on Claude (once `claude_too.md` is built): find my open issues, read
  one, and comment on one, with Ask.

## Steps

0. **Atlassian**: the checks in Step 0, and the CLI if a token works.
1. **Connectors with a header or none**: the records, the client, the
   page, tools and policies, against the test server and, with a token,
   Atlassian.
2. **Tools in chats**: `ConnectorTool`, approval, results, records, the
   Connectors menu, the prompt, `to_llm`.
3. **OAuth**: the storage, Sign in, the callback, refresh, the client
   metadata document. Only if step 0 says Atlassian will take it, or
   another connector needs it.
4. **Later**: stdio connectors, for MCP servers run on nax, with a
   command, arguments and encrypted environment.

Claude gets connectors once both this and `claude_too.md` are built, with
nothing more to do: they're in `Rbbot::Tools.available`, which
`Rbbot::McpServer` lists.

## Open questions

- **Per chat or per project?** Connectors are chosen per chat, starting
  from those marked for new chats. A project could keep its own default,
  so work projects start with Atlassian and others don't.
- **Ask on auto-run.** Is that the right line, or should a chat's Auto
  cover connectors too, with Allow meaning "even when it isn't on
  auto-run"?
- **Searching results.** Search covers messages and scripts, so what a
  connector returned isn't searchable. Index tool calls' results too?
- **Many tools.** Atlassian's dozens of schemas cost every request. If
  per-tool policies aren't enough, a tool that searches a connector's tools
  and loads them on demand, as Claude Code's ToolSearch does, could come
  later.
- **Resources and prompts.** MCP servers can offer those too. Only tools
  are used, for now.
