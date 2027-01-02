# Pi too

Overbee shows what Claude Code is doing in each tmux window (busy ●, waiting ?,
idle ✓). This plan adds the same for `pi` sessions. Most of the work is in the
pi environment, since pi has nothing that reports its state to tmux today. The
overbee changes are small.

Status: complete. Both parts were built on 2026-11-12 (see As built, at the
end). The plan is as it was written, so "today" in it is before that.

## Progress

- [x] Part 1: pi's `tmux-state.ts` extension, in dotbox-private
- [x] Part 1: the status bar's badge, in dotbox's `tmux.conf`
- [x] Part 2: overbee reads `@pi` and shows either agent
- [x] Rollout: installed on frix, nax and khoa

## How Claude's state gets to overbee today

1. Claude Code hooks in dotbox-private's
   `home/.config/claude-{personal,unabridged}/settings.json` run
   `templates/claude-tmux-state.sh busy|waiting|idle|clear`.
2. That script sets (or unsets) the tmux window user option `@claude` on
   `$TMUX_PANE`'s window.
3. Overbee's `Tmux::WINDOW_FORMAT` reads `#{@claude}` into `WindowInfo#claude`.
   `ClaudeSummaryComponent` (dashboard rows) and `terminal_controller.js`'s
   window strip (`CLAUDE_MARKS`, `data-claude`, styled in
   `app/assets/tailwind/application.css`) display it.
4. Separately, dotbox's `home/.config/tmux/tmux.conf` shows the same badge in
   tmux's own status bar via `@claude-indicator`.

Overbee installs nothing on hosts. It only reads tmux, so the pi side has to
write to tmux the same way.

## Why pi needs an extension

Pi 1.5.0 already reports its state through the Program Status Protocol
(OSC 7501: `working`/`blocked`/`done`/`error`/`idle`). But its own docs
(`libexec/pi/docs/terminal-setup.md`, "Program status") say tmux doesn't forward
it. tmux 3.8 here has `allow-passthrough off`, and even with passthrough on, the
sequence would go to the outer terminal rather than become anything overbee could
read. So it's no use for this.

Pi extensions get lifecycle events and can run commands, which is the
equivalent of Claude's hooks. dotbox-private already deploys a pi extension
(`home/.pi/agent/extensions/agent-browser.ts`, symlinked into
`~/.pi/agent/extensions/` by dotbox's `bin/install_dotfiles`), so a second one
fits the existing setup.

## Design decision: a separate `@pi` option

Pi writes its own window option `@pi`, with the same values as `@claude`
(`busy`, `waiting`, `idle`, unset). It does not reuse `@claude`.

- When Claude and pi share a window (two panes), Claude's `SessionEnd` would
  otherwise wipe pi's state, and pi's quit would wipe Claude's.
- The Claude hook script and its settings stay untouched.
- Overbee folds the two into one "agent state" for display, so the UI needs no
  per-agent styling.

## Part 1: pi environment (dotbox-private)

### New file `home/.pi/agent/extensions/tmux-state.ts`

```ts
/**
 * tmux-state Extension
 *
 * Records pi's state on its tmux window as @pi (busy|waiting|idle), unset on
 * quit, so tmux's window list and overbee can show it. The pi counterpart of
 * templates/claude-tmux-state.sh, which does the same for Claude as @claude.
 */
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

type State = "busy" | "waiting" | "idle";

export default function (pi: ExtensionAPI) {
	const pane = process.env.TMUX_PANE;
	if (!pane) return; // not inside tmux

	let prompting = false; // an extension dialog is open
	let compacting = false; // a manual /compact is running outside an agent run

	async function set(state: State | null) {
		const args = state
			? ["set-option", "-w", "-t", pane!, "@pi", state]
			: ["set-option", "-wu", "-t", pane!, "@pi"];
		try {
			await pi.exec("tmux", args, { timeout: 2000 });
		} catch {
			// tmux gone or not on PATH; the badge just doesn't update
		}
	}

	// What to show once whatever just happened is over
	const current = (ctx: { isIdle(): boolean }): State =>
		prompting ? "waiting" : ctx.isIdle() && !compacting ? "idle" : "busy";

	// Only the interactive pi owns the pane. A `pi -p` run from inside it (by a
	// tool, a script, or another agent) inherits TMUX_PANE, and mustn't mark the
	// window idle or clear it on exit.
	const owns = (ctx: { hasUI: boolean }) => ctx.hasUI;

	pi.on("session_start", async (_e, ctx) => { if (owns(ctx)) await set(current(ctx)); });
	pi.on("agent_start", async (_e, ctx) => { if (owns(ctx)) await set(prompting ? "waiting" : "busy"); });
	// agent_end isn't final (retries, queued messages); agent_settled is
	pi.on("agent_settled", async (_e, ctx) => { if (owns(ctx)) await set(prompting ? "waiting" : "idle"); });
	pi.on("ui_prompt_start", async (_e, ctx) => { if (!owns(ctx)) return; prompting = true; await set("waiting"); });
	pi.on("ui_prompt_end", async (_e, ctx) => { if (!owns(ctx)) return; prompting = false; await set(current(ctx)); });
	pi.on("session_before_compact", async (_e, ctx) => { if (!owns(ctx)) return; compacting = true; await set("busy"); });
	pi.on("session_compact", async (_e, ctx) => { if (!owns(ctx)) return; compacting = false; await set(current(ctx)); });
	pi.on("session_compact_failed", async (_e, ctx) => { if (!owns(ctx)) return; compacting = false; await set(current(ctx)); });
	// /new, /resume, /fork and /reload shut down and start again; only quit clears
	pi.on("session_shutdown", async (e, ctx) => { if (owns(ctx) && e.reason === "quit") await set(null); });
}
```

How pi's states map to `@pi`:

| pi                                                        | `@pi`     |
| --------------------------------------------------------- | --------- |
| started, `/new`, `/resume`, `/fork`, `/reload`            | `idle`    |
| agent run (including retries and queued follow-ups)       | `busy`    |
| manual `/compact`                                         | `busy`    |
| extension dialog open (`confirm`/`select`/`input`/…)       | `waiting` |
| run settled: done, error, or aborted with Escape          | `idle`    |
| quit (`/quit`, Ctrl+C/D, SIGHUP, SIGTERM)                 | unset     |

"Waiting" is rarer than with Claude. Pi has no built-in permission prompts or
ask-the-user tool, so it only happens when an extension opens a dialog. That's
the same signal pi uses for OSC 7501's `blocked`.

### `home/.config/tmux/tmux.conf` (public dotbox)

Make the status-bar badge show either agent. A window format falls back from
`@claude` to `@pi`:

```tmux
# claude code or pi session state, set on the window by claude hooks and pi's
# tmux-state extension in dotbox-private
set -g @agent-state '#{?#{@claude},#{@claude},#{@pi}}'
set -g @claude-indicator '#{?#{==:#{E:@agent-state},busy},#[fg=blue]● #[default],#{?#{==:#{E:@agent-state},waiting},#[fg=red#,bold]? #[default],#{?#{==:#{E:@agent-state},idle},✓ ,}}}'
```

(Optionally rename `@claude-indicator` to `@agent-indicator` along with the two
`window-status-*format` lines that use it.) The fallback was checked with
`tmux display -p`: on a busy Claude window it gives `busy`, and on the pi window
it gives an empty string. `tmux source ~/.config/tmux/tmux.conf` applies it.

### Rollout per host

On each machine in `config/hosts.yml` (nax, frix, xps, khoa, nixd) where pi is
used:

1. Pull dotbox and dotbox-private, then run `~/projects/dotbox/bin/install_dotfiles`
   to symlink the extension and the tmux.conf.
2. `tmux source ~/.config/tmux/tmux.conf`.
3. Run `/reload` in already-running pi sessions, or restart them. The extension
   sets `idle` on `session_start`.

Pi auto-discovers `~/.pi/agent/extensions/*.ts`, so no `settings.json` change
is needed.

## Part 2: overbee

Rename the concept from "claude" to "agent" wherever overbee displays it, and
read both options.

### `app/models/tmux.rb`

- `WINDOW_FORMAT` becomes
  `"\#{session_name}:\#{window_index}:\#{window_active}:\#{@claude}:\#{@pi}:\#{window_name}"`.
  The new field goes before `window_name`, which can contain colons and stays
  last. Split with `line.split(":", 6)`.
- `WindowInfo` becomes `Data.define(:session, :index, :active, :agent, :name)`,
  with `as_json` emitting `agent:` in place of `claude:`.
- Fold the two options together, most urgent first, so a window with both
  agents shows whichever one needs attention:

  ```ruby
  AGENT_STATES = %w[waiting busy idle] # most urgent first

  def self.agent_state(*states)
    AGENT_STATES.find { |state| states.include?(state) }
  end
  ```

  `windows` builds `WindowInfo.new(name, index.to_i, active == "1", Tmux.agent_state(claude, pi), window)`.
  Unknown or empty values become `nil`, which replaces the old `.presence`.

### Components

- Rename `ClaudeSummaryComponent` to `AgentSummaryComponent`
  (`app/components/agent_summary_component.rb`). It reads `window.agent`. The
  comment becomes "Which of a session's windows have Claude or pi in them, and
  what they're doing". The marks and colors stay the same.
- `session_row_component.html.erb` renders `AgentSummaryComponent`.

### Terminal page

- `terminal_controller.js`: `CLAUDE_MARKS` becomes `AGENT_MARKS`, and it reads
  `window.agent` and sets `button.dataset.agent`.
- `application.css`: the two `.tab[data-claude=…]` rules become
  `.tab[data-agent=…]`.

`TerminalConnection#send_windows` compares `WindowInfo` values, so a pi state
change triggers a window-strip update with no other change.

### Specs

- `spec/components/claude_summary_component_spec.rb` becomes
  `agent_summary_component_spec.rb`, built with `WindowInfo.new(..., agent, name)`.
  Add a "pi" window to the marks example.
- `spec/components/host_component_spec.rb`: update the `WindowInfo.new` call.
  Its expectation (`"? claude"`) stays the same.
- `spec/models/tmux_spec.rb`: add an example that sets `@pi` (and `@claude`) on
  a window in the test tmux server with `set-option -w`, then checks
  `tmux.windows(...)`'s `agent`. Cover pi alone, Claude alone, and both with
  `waiting` winning. Add a unit example for `Tmux.agent_state` with
  `("idle", "busy") → "busy"`, `("", nil) → nil`, and `("bogus", "idle") → "idle"`.
- `doc/completed/daisy_ui.md` mentions `ClaudeSummaryComponent` and `data-claude`. Leave
  it as history.

## Verified against the pi in `ovb:4`

A prototype of the extension (the code above, plus event logging and a
`/piconfirm` command that opens a `confirm` dialog) was loaded with
`pi -e <scratch>/tmux-state.ts` in `ovb:4`. `tmux show -wv -t ovb:4 @pi` gave:

| action                                 | events logged                                                  | `@pi`   |
| -------------------------------------- | -------------------------------------------------------------- | ------- |
| startup                                | `session_start startup`                                        | idle    |
| prompt that runs `ls doc` with bash    | `agent_start` … `agent_end` (`isIdle()` false) `agent_settled` | busy → idle |
| `/piconfirm`, dialog open              | `ui_prompt_start confirm`                                      | waiting |
| dialog dismissed with Escape           | `ui_prompt_end` (`isIdle()` true)                              | idle    |
| long prompt, then Escape               | `agent_start`, `agent_settled aborted=true`                    | busy → idle |
| `/new`                                 | `session_shutdown new`, `session_start new`                    | idle    |
| `/quit`                                | `session_shutdown quit`                                        | unset   |
| `kill -HUP` on the pi process          | `session_shutdown quit`                                        | unset   |

This confirms:

- `TMUX_PANE` reaches the extension, and `pi.exec("tmux", …)` works from it.
- `agent_end` fires while pi still counts as busy (`isIdle()` false), so idle
  has to come from `agent_settled`.
- SIGHUP (the pane or tmux going away) still runs `session_shutdown`, so the
  option is cleaned up.

Not exercised:

- A real compaction. The `/compact` test went straight to
  `session_compact_failed` on a near-empty session, so `session_before_compact`
  never fired.
- A dialog opened in the middle of an agent run. `ui_prompt_end` should
  return to `busy` there, through the `isIdle()` check.

Test both after install with a longer session, and with an extension that
confirms a tool call.

`ovb:4` was restarted afterwards with a plain `pi`.

## Known gaps

- If pi is killed with SIGKILL or crashes, `@pi` keeps its last value. That
  matches Claude's hooks today. A future overbee change could check
  `#{pane_current_command}` and ignore a stale state when the agent's process
  is no longer in the window. That's left out here.
- Hosts without the extension just never set `@pi`, and look the same as
  today.

## As built

As designed:

- **dotbox-private** has the extension as written above (`50596e0`).
- **dotbox**'s `tmux.conf` has `@agent-state`, falling back from `@claude` to
  `@pi` (`125e46c`). `@claude-indicator` kept its name.
- **overbee** (`4c18901`): `Tmux::WINDOW_FORMAT` reads both options,
  `Tmux.agent_state` picks the most urgent, and `AgentSummaryComponent` and the
  terminal's window strip show it, with specs for pi alone, Claude alone and
  both.

Checked on 2027-01-01: the extension is linked on frix, nax and khoa. xps and
nixd were offline, so they weren't checked. Nothing records the two tests left
for after install, a real compaction and a dialog in the middle of a run.
