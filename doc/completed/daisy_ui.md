# daisyUI and ViewComponent

Overbee's UI is built from daisyUI components, in their default look, rendered
by ViewComponents. The aim is as little UI code of our own as possible: stock
themes, stock component sizes and colors, and markup that follows the examples
in daisyUI's docs, so that what's here reads like those docs.

The first pass (commit `34c8348`) restyled daisyUI to match the old hand-built
design: a custom theme, sizes overridden to the pixel, and ~40 lines of CSS
fighting component defaults. This replaces that with the defaults.

Status: complete. The UI is built this way, and the rules below still hold for
new pages, but for what As built says.

## Rules

- **Themes:** daisyUI's stock `emerald` for light and `abyss` for dark
  (`themes: emerald --default, abyss --prefersdark`). The account dropdown
  picks Auto, Light or Dark, kept in the `overbee_theme` cookie; the layouts
  render a choice as `data-theme`, and Auto leaves it off, so the system's
  setting decides. The terminal page follows the same choice, and its menu
  has the same picker, between the emulator and font pickers.
- **Terminals follow the theme:** the terminal controller passes the theme's
  base colors to the emulator as hex, plus a light ANSI palette on a light page
  (One Light's, with readable greys for white). Emulators that implement the
  optional `setTheme` (xterm.js, wterm) also recolor live when Auto follows the
  system from light to dark; ghostty-web only takes a theme when it mounts.
  The menu's Theme colors `toggle`, beside the theme picker and on by default,
  turns this off per device (the `overbee_theme_colors` cookie): terminals then
  get a classic terminal's background and foreground instead, the dark one they
  had before the themes or One Light's, with the same ANSI palettes.
- **No component overrides.** Use a component's documented modifiers
  (`btn-sm`, `btn-ghost`, `badge-soft`, `modal-bottom sm:modal-middle`, …)
  rather than utilities that change its size, colors or borders. Utilities are
  for layout around components: flex, gap, width, max-height.
- **No custom CSS** beyond the CSS variables the terminal emulators read
  (`--terminal-*`, the background taken from the theme), and
  `--viewport-height`, which the terminal controller keeps. Layout that used to be CSS classes is Tailwind utilities in the markup.
- **Follow the docs' examples:** navbar with an avatar dropdown, `list` with a
  header row, `collapse`, `fieldset` with labels, `hero`, `toast`, `modal` with
  a backdrop that closes it, `join` for a group of buttons.
- **Components** go in `app/components`, using ViewComponent's defaults
  (`.rb` class and a sidecar `.html.erb`, or `call` for one tag). Each one with
  logic, or used in more than one place, has a spec in `spec/components`.

## Install

- daisyUI 5.8.0, vendored as `app/assets/tailwind/daisyui.mjs`. This is daisyUI's
  install for standalone Tailwind, as the app's tailwindcss has no npm.
  tailwindcss-rails keeps that directory out of Propshaft.
- `gem "view_component"`.

## Pages

| Page | Built from |
| --- | --- |
| Layout | `navbar` (`AppHeaderComponent`): brand, plus an avatar `dropdown` holding a `card` with the user's name, the emulator picker and Sign out, bordered with `border-base-300` so it stands apart from what's behind it; `toast` + `alert` for the flash (`FlashComponent`); page on `bg-base-200` |
| Sign in | `hero` |
| Dashboard | Per host, a `list` on `bg-base-100` with a header row (`status` dot, host name) and a `list-row` per session whose `⋮` button opens a `dropdown` `menu` popover with View, Editor and Kill (`SessionRowComponent`), with Claude's state as soft `badge`s (`ClaudeSummaryComponent`). Each host's controls (refresh, auto-refresh, Disable, Delete) are a bordered `dropdown` `card` behind a `⋮` button that turns into a `loading` spinner while the host loads (`HostPanelComponent`). Projects go in a `collapse`, refresh settings use `toggle`, `range` and an `input` with an `s` label (`RefreshSettingsComponent`), disabled hosts are a `list` in a `collapse` after the rest (`DisabledHostsComponent`), Add machine opens a `dropdown` as a popover anchored to its button, holding a `fieldset` with `validator`s (`NewHostFormComponent`), the loading state uses `skeleton` (`HostSkeletonComponent`), and the new session form is a `fieldset` with labels and a `validator` on the name (`NewSessionFormComponent`) |
| Terminal | The header has `btn-ghost` icon buttons, a `status` dot and `tabs tabs-box` for windows (`TerminalHeaderComponent`). The key bar is `btn-sm`, with an armed modifier as `btn-primary` (`KeyBarComponent`). Sheets are `modal modal-bottom sm:modal-middle` with a `modal-backdrop` (`SheetComponent`) |
| Editor | No bar: the editor fills the page, and its way back is in VS Code (`editor_workbench.js`). While the host's editor starts, the project and folder over a `loading` spinner, then an `alert-error alert-soft` with Try again if it couldn't, and `btn-ghost` links back to the projects, and on to rbbot and the terminal (`editors/show`) |
| Theme and emulator pickers | A `join` of `btn`s in one form, each button submitting its value (`PickerComponent`). This replaced the emulator select and its autosubmit Stimulus controller |

## JavaScript

- `terminal_controller` builds the emulator's theme from daisyUI's colors, and
  sets daisyUI classes: `tab`/`tab-active` and
  `text-info`/`text-error` for window tabs, `status-*` for the connection, and
  `btn-primary` for an armed modifier.
- Sheets that only close use `<form method="dialog">`, so `closeCopy` is gone.
- The `autosubmit` controller is gone.

## Size

daisyUI's plugin emits every component, whether used or not, so the CSS is
~330KB minified, ~48KB gzipped. It's fingerprinted and cached, so it's left
whole. Using `include:` to trim it would make any newly used class silently do
nothing until it's added to the list.

## Out of scope

- `public/*.html` error pages, which don't load the app's CSS.
- The emulators' own stylesheets, their dark ANSI palettes, and the terminal's
  font (`FONT` in `terminal_controller.js`).

## As built

Pages above is as it was in November 2026. Since then:

- **`ClaudeSummaryComponent` is `AgentSummaryComponent`**, which shows pi's
  state too (see [pi_too.md](pi_too.md)).
- **There's more custom CSS than the rule allows.** `application.css` also
  styles what daisyUI has no component for, mostly in rbbot's chats: replies'
  Markdown, highlighted code, the composer, attachments and tool output, as
  well as the nav bar's bee and the dashboard's columns.
