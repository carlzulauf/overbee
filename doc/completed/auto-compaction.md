# Auto-compaction

overbee compacts a chat by itself before the model's sent more than a
threshold of tokens. The threshold is set per model, and auto-compaction can
be turned off per model and per chat. overbee is the only thing that
compacts: each model server's own compaction is switched off, so what the
model's given and what overbee records stay the same conversation.

Status: complete. Built, and live on nax since 2026-12-19 (PR #13). How it
works, in detail, is under "Auto-compaction" in `rbbot.md` (The chat). Kept
here are what was decided, what was checked (so it needn't be checked
again), what validation found, and what was built (see As built).

## Progress

- [x] 1. The thresholds, and working out when a chat's due
- [x] 2. Claude Code's and RubyLLM's own compaction switched off, and one that happens anyway logged
- [x] 3. Compaction records: what triggered each, and the model that wrote it
- [x] 4. Summaries written however the conversation fits: whole, from the records, or in pieces
- [x] 5. Compacting before my message
- [x] 6. Compacting after an overflow
- [x] 7. Carrying on after a compaction
- [x] 8. Compacting between rounds of tool calls
- [x] 9. The Models page, the chat's ⋮ menu, labels, the status line, the API and the CLI
- [x] 10. Docs
- [x] 11. Checked in production, 2027-01-01 (see Validation)

## Decisions

These are Carl's (2026-12-19):

1. **overbee alone compacts.** Claude Code's compaction is switched off.
   If Claude Code compacts anyway (a `claude` update renames the switch, say),
   it's **logged as a warning, and the reply goes on**. It isn't stopped.
2. **Thresholds**: 400k for models with a 1M context, frix's qwen4 included;
   200k for those with 256k. They're per model, and can be changed on the
   Models page. The default rule (`LlmModel#default_auto_compact_at`) gives exactly these, so no data
   migration is needed.
3. **Compact before sending**, never after a reply. That's before any request
   to the model: before my message is sent, and between rounds of tool calls
   within a reply. Between tool calls, the cache is warm. Before my message,
   it's warm if I've been active (Claude Code caches for an hour), and likely
   cold otherwise.
4. **With auto-compaction on, the chat always carries on.** A compaction in
   the middle of a reply, or after an overflow, is followed by the reply
   going on by itself. If the conversation's too big to summarize whole, it's
   summarized from the records, in pieces if it has to be.
5. **Per chat**: a toggle on the Compact item's row in the chat's ⋮ menu.
   Compact stays on the left. "Auto", in a subdued color, and the toggle to
   its right are right-aligned on the same row.

## What was checked

Checked on nax (production) and frix, 2026-12-18 and 19, with Claude Code
2.1.351, Ollama 0.40.22 and RubyLLM 2.2.2. The probe used is in the appendix.

### Production

| Server | Models | Context length on nax | Threshold (default rule) |
| --- | --- | --- | --- |
| Claude (personal), Claude (unabridged) | Opus, Sonnet, Haiku 5.5 | 1,000,000 | 400k |
| OpenRouter (Unabridged) | qwen4-max, deepseek-v4.1-flash | 1,000,000 / 1,048,576 | 400k |
| OpenRouter (Unabridged) | glm-5.3-flash | 262,000, **stale**: the catalog says 1,048,576 | 200k until refreshed, then 400k |
| ollama-frix | flint:40b, gemma4:12b, ornith-1.5:35b, qwen3.6:35b, qwen3.8:27b | **NULL**, `max_context_length` 262,144 | 200k (falls back to the maximum) |
| ollama-frix | qwen4:latest | **NULL**, max 1,048,576 | 400k (falls back to the maximum) |

- Nearly all use is Opus: 4,769 replies, with an average context of 97k and
  a maximum of 400k.
- frix's Ollama runs with `OLLAMA_CONTEXT_LENGTH=1048576`, capped at each
  model's own maximum. A loaded gemma4:12b reports 262,144 in `/api/ps`.
  `context_length` is only learned if a model happens to be loaded at a
  refresh, so the Ollama models on nax have none, and the threshold has to
  fall back to `max_context_length`.

### Claude Code

- **It compacts overbee's sessions, and overbee doesn't see it.** Chat 120
  was compacted at 367,392 tokens and chat 96 at 384,527, both by Claude Code
  (`compact_boundary`, `"trigger":"auto"`), both Opus. Chat 96's later
  `/compact` (message 4177) read only 14,858 tokens: it summarized Claude
  Code's summary. overbee's measure, the last reply's `context_tokens`,
  matched Claude Code's `preTokens` to within 200 tokens, so it's a sound one
  to trigger on.
- **What the stream says when it compacts** (`claude -p`, stream-json):
  `system/status {"status":"compacting"}`, then `system/status
  {"compact_result":"success"}` (or `"failed"`, with e.g. `"compact_error":
  "too_few_groups"`), then my message replayed, then `system/compact_boundary
  {"compact_metadata":{"trigger":"auto","pre_tokens":…,"post_tokens":…}}`,
  then a non-replay `user` event: "This session is being continued from a
  previous conversation…". `ClaudeReply#record` ignores the first ones and
  passes the last to `tool_results`, which skips it.
- **The switches.** These were checked by forcing compaction with
  `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=1`:
  `DISABLE_AUTO_COMPACT=1` stops it, and so does `DISABLE_COMPACT=1`, which
  also disables manual and reactive compaction. Set both.
- **With compaction off, the blocking limit is the model's real window, not
  Claude Code's ~400k auto-compact window.** With
  `CLAUDE_CODE_AUTO_COMPACT_WINDOW=100000`, Claude Code compacted at 71k with
  compaction on. With it off, requests of 108k and 119k went through. So a
  400k threshold on a 1M model is safe.
- **At the blocking limit** (simulated with
  `CLAUDE_CODE_BLOCKING_LIMIT_OVERRIDE=30000`), no request is made. The
  stream has an `assistant` event with `"model":"<synthetic>"`, zero usage
  and the text "Prompt is too long", with no stream events before it. The
  result has `"is_error":true,"terminal_reason":"blocking_limit"`, and
  `claude` exits 1. Today `ClaudeReply#assistant` records that text as a
  message of the model's, and the reply fails with it.
- **Interrupting** works in stream-json input mode. Writing
  `{"type":"control_request","request_id":"…","request":{"subtype":"interrupt"}}`
  to stdin gets a `control_response` (`"subtype":"success"`). What had
  streamed is kept, and Claude Code adds a non-replay `user` event,
  "[Request interrupted by user]". The result is `"is_error":true,
  "terminal_reason":"aborted_streaming"`. The same `claude` takes my next
  message, with the session intact. This is how a Claude reply's stopped
  between rounds of tool calls (see "Between tool calls" under Auto-compaction in `rbbot.md`).
- Claude Code's prompt cache lasts an hour (`ephemeral_1h_input_tokens` in
  its usage).

### Ollama

- **On `/v1`, it truncates, unless even the last message doesn't fit.**
  `/v1/chat/completions` is what RubyLLM's Ollama provider uses. A
  conversation over `num_ctx` gets a 200: Ollama drops the oldest messages,
  keeping the system prompt and the last one, and says so only in
  `usage.prompt_tokens` (a 38k-token conversation to a 16k model came back
  as 44). It's a 400, `invalid_request_error`, "the prompt is longer than
  the context length currently available to the model; …", raised by
  RubyLLM as `ContextLengthExceededError`, only when what's kept is still
  too long. The plan first said it always refuses; that was checked with a
  single long message, which is the second case.
- The native `/api/chat` refuses instead, with `"truncate": false`
  ("request (19235 tokens) exceeds the available context size (16384
  tokens)"). `/v1` ignores it, and takes no `num_ctx` either, so overbee
  notices instead: a reply whose prompt came back at under half what was
  sent, when that was at least the model's length, is discarded and taken
  as an overflow (`ChatReply#truncated?`).
- `usage.prompt_tokens` includes the cached prompt (the same request twice
  gave 11,414 both times, the second with 11,413 cached).
- These were checked with temporary copies of gemma4:12b at `num_ctx` 4096
  and 16384 (`/api/create`, then `/api/delete`).

### OpenRouter

- **It doesn't compress unless asked**, and overbee doesn't ask. A
  307k-token prompt to unpinned glm-5.3-flash was billed for all 307,207
  tokens: it went to a provider with a 1M window.
- **Over a model's real limit** (mistral-small-24b, 32k, from its one
  provider), it's a 400: `"Provider returned error"`, with the provider's own
  message in `metadata.raw` ("Input too long: 62076 input tokens, limit is
  32768", `context_length_exceeded`). RubyLLM joins the two, and the result
  only maps to `ContextLengthExceededError` because it happens to match
  `/input[_\s-]?token/`. Another provider's wording might not, so overflow
  is also judged by the estimate (`ChatReply#overflow?`).

### RubyLLM 2.2.2

- `Chat#with_compaction` (provider-side compaction; for OpenRouter, a plugin
  that drops messages from the middle) is off unless asked:
  `@compaction = nil`. `Configuration#context_budget`, which leaves old tool
  results out of requests, defaults to nil.
- `Tool#halt(result)` ends the turn once the round's other calls have
  finished, with `result` as the call's result, and without asking the model
  again (`lib/ruby_llm/tool.rb`). That's how a RubyLLM reply's stopped between
  rounds of tool calls.
- `Chat#count_tokens` needs a provider endpoint that Ollama and OpenRouter
  don't have, so tokens are estimated from characters instead: about 2.8 a
  token for dense text, measured on OpenRouter. Use **3**.

### Manual compactions so far

These are production's, on Opus: 400k tokens read, 7.1k written, in 56s;
275k, 5.2k, 40s; 15k, 3.5k, 26s. Summaries ran 8–17k characters.

## Validation

**In development, on frix**, against Ollama, with a copy of gemma4:12b at
`num_ctx` 16384, in chats driven through `ChatReplyJob`:

- **Before my message**, compacting at 5.3k: two compactions, and the last
  question was answered right from the summaries.
- **Between tool calls**, at 7k: three mid-reply compactions that carried
  on, one written from the records at about 14.5k tokens, and the reply
  finished.
- **Overflow** (a 27k-token conversation): Ollama answered from 4,166
  tokens of it; that was taken as an overflow, and the compaction was
  written from the records. gemma then thought until the 16k context was
  full, so the summary came back empty, and the chat failed saying so. A
  test model this small leaves too little room; the real ones have 256k.
- With auto-run on, in overbee's own directory, a model wandering off the
  task edited `app/models/chat.rb` in the main checkout. Validate in a
  scratch project, with auto-run off.

OpenRouter and Claude weren't run for real: their overflow and interrupt
are covered by specs from recorded streams
(`spec/fixtures/files/claude/blocking_limit.jsonl`, recorded with
`CLAUDE_CODE_BLOCKING_LIMIT_OVERRIDE=100`; `compact_boundary.jsonl`, from
PR #12's `compaction_mid_turn.jsonl`), and the interrupt was checked by
hand against `claude` on frix.

**In production**, checked on nax on 2027-01-01, 13 days after the deploy:

- [x] **Thresholds**: every model's is as the default rule says: 400k for
  those with 1M, 200k for Ollama's with 256k. OpenRouter's glm is now
  glm-5.3-flashx, at 1,048,576 and 400k, so the stale length is gone.
- [x] **Claude Code hasn't compacted** a session since the deploy: the
  newest `compact_boundary` in its session files is from half an hour
  before it, and the tripwire's warning isn't in the log. The probe wasn't
  run again, as real chats have shown the same: two Claude chats got to
  400k, past the 367k to 385k where Claude Code used to compact them.
- [x] **overbee has**, three times, all `mid_reply`: two Claude chats, at
  401,457 and 400,878 tokens, and a Qwen4 one on Ollama, at 400,346.

No chat there has yet been compacted by `before_message` or `overflow`.
Those rest on the specs and the runs in development above.

## As built

Built in the plan's steps, except that carrying on (7) came before overflow
(6), which needs it.

- **The threshold and the estimate**: `LlmModel#auto_compact_threshold`,
  `Chat#context_estimate` and `Chat#compaction_due?`.
- **Compacting**: `Compaction` picks how the summary's written, and
  `Compaction::Pieces` writes it in pieces. `Chat#compaction_summarizer`
  picks the model.
- **Stopping between rounds**: `Tool#halt` in `ChatReply`, and an interrupt
  in `ClaudeReply`.
- **Others' compaction**: switched off in `ClaudeCli::REPLY_ENV` and
  `ChatReply`, with the tripwire in `ClaudeReply#notice_compaction`.
- **The switches**: `LlmModelRowComponent` for a model, and
  `ChatCompactItemComponent` for a chat.

Where it differs from the plan:

- **Ollama doesn't always refuse a conversation that's too long**, as the
  plan had it. On `/v1` it mostly drops the oldest messages and answers from
  the rest, so `ChatReply#truncated?` notices that and takes it as an
  overflow (see What was checked).

## Not doing

- **Compacting after a reply**: decided against (see Decisions).
- **Keeping the last few exchanges word for word** after a summary, as Claude
  Code's `preservedSegment` does. It would help most mid-reply, and needs a
  compaction to name the last message it covers. Later, if mid-reply
  summaries lose the thread.
- **OpenRouter's `transforms: []`**, against its `middle-out` default for
  endpoints of 8k or less. None of overbee's models are that small, and it
  hasn't been checked that OpenRouter still takes it.
- **A CLI command for the per-chat switch.**

## Appendix: the Claude Code probe

This runs `claude` as `ClaudeReply` does, but without MCP, on nax, where the
Claude config directories are. It sends one message a turn, each about 11k
tokens, and prints each result, any `system` event, and each request's size.
To use it, save it as `probe.rb`, then:

```
ssh nax "BATCHES=5 ruby /dev/stdin '{\"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE\":\"1\"}'" < probe.rb
```

The JSON is extra environment for `claude`. Remove
`/tmp/overbee-compact-test-*` and
`~/.config/claude-personal/projects/-tmp-overbee-compact-test-*` afterwards.
To record a fixture, add `--include-partial-messages` (as `ClaudeReply`
does) and write every line out instead of summarizing it.

```ruby
require "json"
require "open3"

extra = JSON.parse(ARGV[0])
dir = "/tmp/overbee-compact-test-#{Process.pid}"
Dir.mkdir(dir)
env = {
  "HOME" => Dir.home, "PATH" => ENV["PATH"], "LANG" => "C.UTF-8",
  "CLAUDE_CONFIG_DIR" => File.expand_path("~/.config/claude-personal"), "DISABLE_AUTOUPDATER" => "1",
  "CLAUDE_CODE_DISABLE_AUTO_MEMORY" => "1", "CLAUDE_CODE_DISABLE_ADVISOR_TOOL" => "1", "CLAUDE_CODE_DISABLE_CLAUDE_MDS" => "1"
}.merge(extra)
args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--replay-user-messages",
  "--model", ENV.fetch("MODEL", "claude-haiku-5-5"), "--system-prompt", "You are terse.", "--tools", "",
  "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands"]

filler = (1..1500).map { |i| "item#{i} #{%w[alpha beta gamma delta epsilon][i % 5]}" }.join(", ")
messages = ["Remember the code word PELICAN. Reply OK.",
  *(1..Integer(ENV.fetch("BATCHES", "5"))).map { |n| "Batch #{n} of data to ignore: #{filler}. Reply OK." },
  "What was the code word? One word."]

Open3.popen3(env, "claude", *args, unsetenv_others: true, chdir: dir) do |stdin, stdout, stderr, wait|
  # One message a turn: claude joins messages written together into one turn
  send_next = lambda do
    if (message = messages.shift)
      stdin.puts({type: "user", message: {role: "user", content: message}}.to_json)
      stdin.flush
    else
      stdin.close
    end
  end
  send_next.call
  context = 0
  stdout.each_line do |line|
    event = JSON.parse(line) rescue next
    if event["type"] == "assistant" && (usage = event.dig("message", "usage"))
      context = usage.values_at("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens").compact.sum
    end
    if event["type"] == "system" && !%w[init].include?(event["subtype"])
      puts "system/#{event["subtype"]} #{event.except("type", "subtype", "uuid", "session_id").to_json[0, 300]}"
    end
    next unless event["type"] == "result"
    puts "result context=#{context} #{event.slice("is_error", "terminal_reason", "result").to_json[0, 200]}"
    send_next.call
  end
  error = stderr.read
  puts "STDERR: #{error[0, 400]}" unless error.empty?
  puts "EXIT: #{wait.value.exitstatus}"
end
```

To interrupt, write this to stdin while the model's answering. It's answered
by a `control_response`, then the result:

```json
{"type":"control_request","request_id":"req_1","request":{"subtype":"interrupt"}}
```
