# daisyUI and ViewComponent

Overbee's UI is built from daisyUI components, in their default look, rendered
by ViewComponents. The aim is as little UI code of our own as possible: stock
themes, stock component sizes and colors, and markup that follows the examples
in daisyUI's docs, so that what's here reads like those docs.

The first pass (commit `34c8348`) restyled daisyUI to match the old hand-built
design: a custom theme, sizes overridden to the pixel, and ~40 lines of CSS
fighting component defaults. This replaces that with the defaults.

## Rules

- **Themes:** daisyUI's own `light` and `dark`, picked by the system's color
  scheme (`@plugin "./daisyui.mjs";` with no options). The terminal page is
  always `data-theme="dark"`, as it frames a dark terminal.
- **No component overrides.** Use a component's documented modifiers
  (`btn-sm`, `btn-ghost`, `badge-soft`, `modal-bottom sm:modal-middle`, …)
  rather than utilities that change its size, colors or borders. Utilities are
  for layout around components: flex, gap, width, max-height.
- **No custom CSS** beyond the CSS variables the terminal emulators read
  (`--terminal-*`), and `--viewport-height`, which the terminal controller
  keeps. Layout that used to be CSS classes is Tailwind utilities in the markup.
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
| Layout | `navbar` (`AppHeaderComponent`): brand, plus an avatar `dropdown` holding a `card` with the user's name, the emulator picker and Sign out; `toast` + `alert` for the flash (`FlashComponent`); page on `bg-base-200` |
| Sign in | `hero` |
| Dashboard | Per host, a `list` on `bg-base-100` with a header row (`status` dot, host name) and a `list-row` per session (`SessionRowComponent`), with Claude's state as soft `badge`s (`ClaudeSummaryComponent`). Projects go in a `collapse`, refresh settings use `toggle`, `range` and an `input` with an `s` label (`RefreshSettingsComponent`), the loading state uses `skeleton` (`HostSkeletonComponent`), and the new session form is a `fieldset` with labels and a `validator` on the name (`NewSessionFormComponent`) |
| Terminal | The header has `btn-ghost` icon buttons, a `status` dot and `tabs tabs-box` for windows (`TerminalHeaderComponent`). The key bar is `btn-sm`, with an armed modifier as `btn-primary` (`KeyBarComponent`). Sheets are `modal modal-bottom sm:modal-middle` with a `modal-backdrop` (`SheetComponent`) |
| Emulator picker | `join` of `btn`s, one form with a submit button per emulator (`EmulatorSwitcherComponent`). This replaced the select and its autosubmit Stimulus controller |

## JavaScript

- `terminal_controller` sets daisyUI classes: `tab`/`tab-active` and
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
- The emulators' own stylesheets, and the terminal's colors and font, which
  are the emulator's (`THEME` and `FONT` in `terminal_controller.js`).
